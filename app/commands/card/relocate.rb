# frozen_string_literal: true

# Moves a card to another project of its organisation, or to another workflow, or both (ADR 0004).
# A card is always on one of its project's workflows, so:
#
# - with no status, the card keeps the one it has, which is only possible when the destination
#   (a project, or no project) uses the card's workflow — else it refuses with `workflow_needed`,
#   and the person picks;
# - with a status, the card lands there, and the status must be on a workflow the destination
#   uses. Within the card's own workflow that is an ordinary move, judged like Card::Move's; from
#   another workflow it is an arrival, judged on the status's entry rules and card limit.
#
# A closed card may change project when it keeps its status, but not workflow: a closed card holds
# its status (Card#closed_card_cannot_move), and reopening it first is the honest way round.
#
# Keeping its status while changing project is still an arrival in the destination project: an
# open card answers to the status's entry rules and to its card limit there, which counts one
# project's cards. A closed card is on no board, so neither has anything to say about it.
#
# An arrival from another workflow is written with Card#arrive!, because Stateful's graph only
# knows the card's current workflow; the rules above are what a person's move answers to. It is
# still a person's move, so a status that closes the cards arriving in it closes this one.
#
# The project and status may be given as records or as ids, so a caller holding only what a person
# submitted (a form, the API) gets the same refusals: an id that is named but is not there is
# `project_missing` or `status_missing`, never "no project" or "keep its status" — that would
# quietly detach the card from its project. A blank id is none.
class Card::Relocate < Card::HistoryCommand
  include Card::Confirmable

  prop :project, _Nilable(_Union(::Project, String))
  prop :status, _Nilable(_Union(::Status, String)), default: nil
  # Recorded on the transition beside the actor — Card::Undo names the relocation it undoes.
  prop :metadata, Hash, default: -> { {} }
  # Card::Undo reopened the card first, in this transaction.
  prop :reopened, _Boolean, default: false

  def perform
    @project = find_project
    @status = find_status
    lock_destination
    from = { project_id: @card.project_id, status_id: @card.current_state }
    was_closed = @card.closed?
    workflows = @project ? @project.workflows.active : @card.organisation.workflows.active
    if @status.nil?
      refuse!(:workflow_needed) if !workflows.exists?(id: @card.workflow.id)
    elsif !workflows.exists?(id: @status.workflow_id)
      refuse!(:workflow_not_used)
    end

    if @status.nil? || @status.id == @card.current_state
      keep_status
    else
      move_to_status
    end
    undo_token('relocate', **from, reopen: !was_closed && @card.closed?)
  end

  private

    def find_project
      return nil if @project.blank?

      project = @project.is_a?(String) ? ::Project.find_by(id: @project) : @project
      refuse!(:project_missing) if project.nil? || project.organisation_id != @card.organisation_id
      project
    end

    def find_status
      return @status if !@status.is_a?(String)
      return nil if @status.blank?

      ::Status.active.find_by(id: @status) || refuse!(:status_missing)
    end

    # The one lock order (LockOrder, ADR 0005): the workflows the card leaves and joins, shared, so
    # neither can be archived or have its rules edited meanwhile; both projects, so neither can
    # stop using its workflow meanwhile; the status the card leaves and the one it lands in,
    # so a relocation and a move take turns rather than deadlock and the occupancy a card limit is
    # judged on is the status's real one; then the card. Keeping its status, both are the one the
    # card has. That is read before the card is locked. A card somebody moved meanwhile into a
    # status locked here is fine; moved anywhere else, locking its new status after the card would
    # invert the order, so it is refused, and the person tries again from where it is. Whether the
    # destination uses the workflow is read after, under the locks.
    def lock_destination
      source = @card.status
      source_project_id = @card.project_id
      destination = @status || source
      begin
        lock_card!(shared: [@card.workflow, @status&.workflow],
                   projects: [@card.project, @project], statuses: [source, destination])
      rescue ActiveRecord::RecordNotFound => e
        # A project deleted while this waited: the source's deletion detached the card.
        raise if e.model != 'Project'

        refuse!(:card_moved) if source_project_id && !::Project.exists?(source_project_id)
        refuse!(:project_missing)
      end
      refuse!(:card_moved) if @card.project_id != source_project_id
      refuse!(:status_missing) if @status&.archived?
      refuse!(:card_moved) if [source&.id, destination&.id].exclude?(@card.current_state)
    end

    # Only the project changes, if it does — an arrival in the destination project at the card's
    # own status.
    def keep_status
      refuse!(:action_unavailable) if @card.project_id == @project&.id

      if !@card.closed?
        @status = @card.status
        adopt(Workflow::Rules.new(@card.workflow, actor: @actor)
                .check_entry(@card, @status, occupancy:))
        # Closed on arrival is for a card that arrives, so only a reopening can start it here.
        if @reopened
          confirm!('relocate', starting: @status.in_progress?, project_id: @project&.id.to_s)
        end
      end
      change_project
    end

    def move_to_status
      rules = Workflow::Rules.new(@status.workflow, actor: @actor)
      metadata = { **@metadata, actor_id: @actor.id }
      if @status.workflow_id == @card.workflow.id
        adopt(rules.check(@card, @status, occupancy:))
        confirm_arrival!
        @card.update!(board_position: last_position)
        @card.transition_to!(@status.id, metadata:)
      else
        adopt(rules.check_entry(@card, @status, occupancy:))
        confirm_arrival!
        @card.update!(board_position: last_position)
        @card.arrive!(@status.id, metadata: metadata.merge(source: 'relocate'))
      end
      change_project
    end

    def confirm_arrival!
      return if @card.closed?

      confirm!('relocate', closing: !@status.arrival_outcome.nil?,
                           starting: starts?(@status, reopened: @reopened),
                           project_id: @project&.id.to_s, status_id: @status.id)
    end

    # A project change goes into the card's history (CardEvent) whether or not a move came with
    # it: keeping its status writes no transition, so without the event the relocation and its
    # undo would leave no trace. The projects are named by value, as they were then.
    def change_project
      from = @card.project
      return if from&.id == @project&.id

      @card.update!(project: @project)
      details = { from_project_id: from&.id, from_project_name: from&.name,
                  to_project_id: @project&.id, to_project_name: @project&.name }
      details[:undo] = true if @metadata.key?(:undo_of)
      @card.events.create!(action: 'relocate', actor_id: @actor.id, details:)
    end

    # The destination's open cards in the destination project — a card limit counts one project's
    # cards (ADR 0004).
    def occupancy
      Card.where(organisation_id: @card.organisation_id, project_id: @project&.id, closed_at: nil)
          .at_status(@status).where.not(id: @card.id).count
    end

    # The end of the status's one shared order.
    def last_position
      Card.where(closed_at: nil).at_status(@status).where.not(id: @card.id)
          .maximum(:board_position).to_i + 1
    end
end
