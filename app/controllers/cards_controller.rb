# frozen_string_literal: true

class CardsController < ApplicationController
  include ControllerConcerns::Crud
  include ControllerConcerns::FieldLevelWrites
  include ControllerConcerns::SyncFragment

  syncs :index, :show

  before_action :set_command_resource, only: %i[move close reopen undo relocation relocate]

  PER_COLUMN_LIMIT = 50

  KanbanColumn = Data.define(:status, :cards, :total)

  # A board shows one workflow's statuses (ADR 0004): for one project — `?project_id=` and
  # `?workflow_id=`, one of the workflows the project uses, its default when none is named — or
  # across every project in the organisation that uses it, `?workflow_id=…&across=organisation`.
  #
  # Landing with no project picks up where the viewer left off, and only asks when it genuinely
  # cannot know — see `resolve_board_project`. A workflow the project no longer uses (a refetch
  # after somebody removed it) falls back to the default rather than failing.
  def index
    return load_organisation_board if organisation_board?
    # A refetch of an organisation-wide board whose workflow was archived, or of a project board
    # whose project stopped using the workflow on screen, answers 404 like any other board that no
    # longer exists, rather than morphing another board's columns in under the old heading. A full
    # page load falls back to the project's default instead.
    return head(:not_found) if sync_fragment? && params[:across] == 'organisation'

    @projects = selectable_projects
    @project = resolve_board_project
    return head(:not_found) if sync_fragment? && !refetched_board_resolved?
    return render_project_picker if @project.nil?

    session[:board_project_id] = @project.id
    @workflows = @project.workflows.active.order(:name).to_a
    @workflow = @workflows.find { it.id == params[:workflow_id] }
    return head(:not_found) if @workflow.nil? && sync_fragment? && params[:workflow_id].present?

    @workflow ||= @project.default_workflow
    @kanban_columns = kanban_columns_for(@workflow)
    @rules = Workflow::Rules.new(@workflow, actor: Current.user)
  end

  # Where the card could go: a project of its organisation (or none), one of the workflows that
  # project uses, and a status there, preselected — its own when the workflow is the card's, else
  # the one Workflow#status_matching picks by category. Changing the project or workflow
  # resubmits this page, so the preview is always the server's answer.
  def relocation
    @destination_projects = Project.where(organisation_id: @resource.organisation_id).order(:name)
    @destination = if params.key?(:project_id)
                     @destination_projects.find { it.id == params[:project_id] }
                   else
                     @resource.project
                   end
    @workflows = (@destination ? @destination.workflows : @resource.organisation.workflows)
                 .active.order(:name).to_a
    @workflow = @workflows.find { it.id == params[:workflow_id] } ||
                @workflows.find { it == @resource.workflow } ||
                @destination&.default_workflow || @workflows.first
    @statuses = @workflow.statuses.active.in_board_order.includes(:stage).to_a
    @preselected = @statuses.find { it.id == @resource.current_state } ||
                   @workflow.status_matching(@resource.status, live: @statuses)
  end

  # Moves the card to another project or workflow (Card::Relocate), after the relocation page
  # showed where it lands, and offers to put it back where it was (Card::Undo).
  def relocate
    project = params[:project_id].presence &&
              Project.find_by(id: params[:project_id], organisation_id: @resource.organisation_id)
    status = params[:status_id].presence && Status.active.find_by(id: params[:status_id])
    # A project or status that was named but is not there is a refusal, never "no project" or
    # "keep its status" — that would quietly detach the card from its project.
    from = { project_id: @resource.project_id, status_id: @resource.current_state }
    was_closed = @resource.closed?
    result = if params[:project_id].present? && project.nil?
               ApplicationCommand::Result.new(reason: :project_missing, interpolations: {},
                                              warnings: [], value: nil)
             elsif params[:status_id].present? && status.nil?
               ApplicationCommand::Result.new(reason: :status_missing, interpolations: {},
                                              warnings: [], value: nil)
             else
               Card::Relocate.call(card: @resource, actor: Current.user, project:, status:)
             end
    if result.ok?
      @resource.reload
      message = [t('flash.cards.relocated', status: @resource.status_label),
                 *result.warning_messages].join(' ')
      flash[:undo] = { action: 'relocate', **from, message:, moved_project_id: project&.id,
                       transition_id: @resource.current_transition.id,
                       reopen: !was_closed && @resource.closed? }.stringify_keys
      redirect_to card_path(@resource), status: :see_other
    else
      flash[:alert] = result.message
      redirect_to relocation_card_path(@resource, project_id: params[:project_id].presence),
                  status: :see_other
    end
  end

  # Moves the card to a status (Card::Move), from the board's drop or the card panel's Advance,
  # Pause, Resume and Move to. The board sends a destination anchor too. A reorder within the
  # card's own status is not a move, so it offers no undo.
  def move
    from = @resource.current_state
    was_closed = @resource.closed?
    result = Card::Move.call(card: @resource, to: params[:status_id].to_s, actor: Current.user,
                             before: params[:before_card_id], after: params[:after_card_id])

    respond_to_command(result) do
      @resource.reload
      next t('flash.cards.moved', status: @resource.status_label) if from == @resource.current_state

      closed_on_arrival = !was_closed && @resource.closed?
      message = if closed_on_arrival
                  t('flash.cards.moved_and_closed', status: @resource.status_label,
                                                    outcome: @resource.outcome.name)
                else
                  t('flash.cards.moved', status: @resource.status_label)
                end
      [message, { action: 'move', status_id: from, reopen: closed_on_arrival,
                  transition_id: @resource.current_transition.id }]
    end
  end

  def close
    outcome = Outcome.find_by(id: params[:outcome_id])
    result = Card::Close.call(card: @resource, outcome:, actor: Current.user)
    respond_to_command(result) do
      [t('flash.cards.closed', outcome: outcome.name), { action: 'close' }]
    end
  end

  def reopen
    outcome_id = @resource.outcome_id
    respond_to_command(Card::Reopen.call(card: @resource, actor: Current.user)) do
      [t('flash.cards.reopened'), { action: 'reopen', outcome_id: }]
    end
  end

  # Runs the opposite of what the undo bar names (Card::Undo). Not itself undoable: the bar it
  # leaves behind is a plain notice.
  def undo
    undo = params.expect(undo: Components::Card::UndoBar::FIELDS)
    result = Card::Undo.call(card: @resource, actor: Current.user,
                             action: undo[:action].to_s, transition_id: undo[:transition_id],
                             status_id: undo[:status_id], outcome_id: undo[:outcome_id],
                             project_id: undo[:project_id],
                             moved_project_id: undo[:moved_project_id],
                             reopen: ActiveModel::Type::Boolean.new.cast(undo[:reopen]) || false)
    respond_to_command(result) { t('flash.cards.undone') }
  end

  # The card form's edit. Title, type, description and project are written by the form's own
  # save, filtered to the fields that actually changed (FieldLevelWrites); a changed assignee goes
  # through Card::Assign in the same transaction. Status and closure are not on the form and not
  # writable here at all — they have commands of their own (ADR 0003).
  #
  # A sync client refetches its own fragment off the broadcast, so it has no use for a response
  # body: 204, or a bare 422 it reverts on. Nothing is returned about stream heads — the client
  # adopts a head only from a rendered fragment, and learns the new one from the signal.
  def update
    return super if !sync_write?

    save_resource_on_update
    return head :unprocessable_content if @resource.errors.any?

    head :no_content
  end

  private

    def sync_write? = request.headers.key?('X-Sync-Request')

    def set_command_resource
      @resource = collection.find(params[:id])
    end

    # A command's answer, for whichever client asked. The block answers the message, or the
    # message and what Card::Undo needs to take it back, or nothing when there is nothing to say.
    #
    # A form gets the card page again, with an alert saying why not, or with what happened (and
    # any warning, such as a card limit passed) — shown with an Undo when the block named one.
    #
    # The board's sync write gets a 422 whose body is the reason, which it shows as it puts the
    # card back; else the undo bar itself, rendered bare for it to show outside its <sync-stream>
    # (there is no page to carry a flash), or 204 when there is nothing to undo.
    def respond_to_command(result)
      if sync_write?
        return render plain: result.message, status: :unprocessable_content if result.refused?

        message, undo = yield
        return head :no_content if undo.nil?

        return render_undo_bar(undo:, message: [message, *result.warning_messages].join(' '))
      end

      if result.ok?
        message, undo = yield
        message = [message, *result.warning_messages].join(' ')
        if undo
          flash[:undo] = { **undo, message: }.stringify_keys
        else
          flash[:notice] = message
        end
      else
        flash[:alert] = result.message
      end
      redirect_to card_path(@resource), status: :see_other
    end

    def render_undo_bar(undo:, message:)
      undo = { **undo, message: }.stringify_keys
      render Components::Card::UndoBar.new(card: @resource, undo:, remote: true), layout: false
    end

    # Expose the card's org and project so SiteHeader (which reads them as
    # controller variables) can render the matching selections.
    def set_resource
      super
      @organisation = @resource.organisation
      @project = @resource.project
    end

    # The form's own fields save as Crud saves them; a changed assignee is then Card::Assign's
    # write, in the same transaction, so a refused assignee leaves the rest unsaved too.
    def save_resource_on_update(...)
      saved = false
      Card.transaction do
        saved = super
        if saved && !assigned_from_form?
          saved = false
          raise ActiveRecord::Rollback
        end
      end
      saved
    end

    def assigned_from_form?
      attributes = baseline_filtered(params.expect(card: writable_attrs))
      return true if !attributes.key?(:assignee_id)

      id = attributes[:assignee_id].presence
      return true if id == @resource.assignee_id

      assignee = id && User.find_by(id:)
      if id && assignee.nil?
        @resource.errors.add(:assignee, I18n.t('commands.refused.not_a_member', person: id))
        return false
      end

      result = Card::Assign.call(card: @resource, assignee:, actor: Current.user)
      @resource.errors.add(:assignee, result.message) if result.refused?
      result.ok?
    end

    def resource_for_new = collection.new(new_card_defaults)
    def resource_for_create = super.tap { it.creator = Current.user }

    # Seeds the new-card form from `?organisation_id=…&project_id=…`. The site header passes the
    # currently scoped org/project so a freshly opened form already targets them. We only honour
    # ids the user can actually pick, so a stale or hand-crafted query string can't slip a foreign
    # org or project into the form.
    #
    # Opens on the viewer's personal organisation rather than on nothing. Every card has an
    # organisation, and the form's select has no blank option, so "nothing" would silently mean
    # "whichever org sorts first" — somebody else's shared one, on a form that looks like a
    # private note.
    #
    # No safe navigation: every user owns a personal organisation from the moment they are
    # created. If that ever stops being true this should say so loudly rather than quietly hand
    # the form the wrong tenant, which is the exact failure the paragraph above describes.
    def new_card_defaults
      defaults = { organisation_id: Current.user.personal_organisation.id }

      org_id = params[:organisation_id].presence
      if org_id && Current.user.organisation_ids.include?(org_id)
        defaults[:organisation_id] = org_id

        project_id = params[:project_id].presence
        if project_id && ::Project.exists?(organisation_id: org_id, id: project_id)
          defaults[:project_id] = project_id
        end
      end

      defaults
    end

    def location_after_save = @resource

    # One column per live status of the workflow, in board order. Each carries up to
    # PER_COLUMN_LIMIT cards plus a total for the badge.
    #
    # Filtered on the status id, not its name: the row is the identity, so renaming a status
    # relabels the board rather than emptying it.
    #
    # Closed cards are excluded. They keep their status so reopening changes nothing, but they are
    # not work in progress and a board is a list of work in progress.
    def kanban_columns_for(workflow)
      workflow.statuses.active.in_board_order.includes(:stage).map do |status|
        scope = board_scope.at_status(status)

        # `selecting_current_state` last, and only on the fetch: a relation carrying a custom
        # SELECT cannot be counted in SQL, and the total below counts this same scope.
        cards = scope.selecting_current_state.in_board_order.includes(:project)
                     .limit(PER_COLUMN_LIMIT).to_a

        total = cards.size < PER_COLUMN_LIMIT ? cards.size : scope.count

        KanbanColumn.new(status:, cards:, total:)
      end
    end

    def collection = Card.visible_to(Current.user)

    # The board's scope: what the viewer can see, narrowed to the one project whose workflow is on
    # screen. Separate from `collection` because Crud uses that for every other action, and a
    # filter belonging to one view has no business narrowing `show` or `update`.
    #
    # The organisation-wide board narrows to the workflow's organisation instead: every card on
    # the workflow is in it, whatever its project, or none.
    def board_scope
      return collection.where(project_id: @project.id, closed_at: nil) if @project

      collection.where(organisation_id: @workflow.organisation_id, closed_at: nil)
    end

    def organisation_board? = params[:across] == 'organisation' && organisation_board_workflow

    # Memoised, and callable before the action body, like `resolve_board_project`.
    def organisation_board_workflow
      return @organisation_board_workflow if defined?(@organisation_board_workflow)

      @organisation_board_workflow =
        params[:workflow_id].presence &&
        Workflow.active.find_by(id: params[:workflow_id],
                                organisation_id: Current.user.organisation_ids)
    end

    # The projects using the organisation-wide board's workflow, which its switcher lists and its
    # cards name.
    def organisation_board_projects
      @organisation_board_projects ||=
        Project.joins(:project_workflows)
               .where(project_workflows: { workflow_id: organisation_board_workflow.id })
               .order(:name).to_a
    end

    def load_organisation_board
      @organisation_wide = true
      @workflow = organisation_board_workflow
      @board_projects = organisation_board_projects
      @kanban_columns = kanban_columns_for(@workflow)
      @rules = Workflow::Rules.new(@workflow, actor: Current.user)
    end

    # `?project_id=`, else the last board this session looked at, else the only project there is.
    # nil means "cannot tell" and the picker is rendered — never a silent pick, because landing on
    # somebody else's board and not noticing is worse than one extra click.
    #
    # Every candidate is resolved against `selectable_projects`, so a stale or hand-crafted id
    # falls through to the picker rather than leaking a project the viewer cannot see.
    # Memoised, and deliberately callable before the action body: `sync_stream_names` has to name
    # the project's stream *before* any data is read (see SyncFragment), and it cannot do that
    # without resolving the same project the board is about to render.
    def resolve_board_project
      return @resolve_board_project if defined?(@resolve_board_project)

      @resolve_board_project = find_selectable(params[:project_id]) ||
                               (selectable_projects.one? ? selectable_projects.first : nil) ||
                               find_selectable(session[:board_project_id])
    end

    def find_selectable(id) = id.presence && selectable_projects.find { it.id == id }

    # A refetch is a rendered board asking for itself again, so only the board it asked for will
    # do. The picker is not a fragment the client can morph, and the full page's fallbacks would
    # hand a tab left open on a deleted project somebody else's board. Anything else is a 404,
    # which the <sync-stream> client shows as "gone".
    def refetched_board_resolved?
      return false if @project.nil?

      params[:project_id].blank? || @project.id == params[:project_id]
    end

    def render_project_picker = render_plex_view(action: 'choose_project')

    # Memoised: the picker renders this and `resolve_board_project` validates against it, and they
    # should not disagree or pay twice.
    def selectable_projects
      @selectable_projects ||=
        Project.where(organisation_id: Current.user.organisation_ids).order(:name).to_a
    end

    # The streams this page's content depends on, named without touching the database — read
    # before the rows, per ControllerConcerns::SyncFragment. The board depends on every org the
    # viewer belongs to, their personal one included; a card detail page depends only on that card.
    #
    # `?project_id=` does not add `project:<id>`. Filtering changes which cards are *displayed*, not
    # which writes can change them — a card joining or leaving the filtered project still arrives on
    # its organisation stream, because that is where card writes go. The project's own stream exists
    # for its NAME, and the only thing rendering that name here is the picker, which sits outside
    # <sync-stream> and is not morphed anyway.
    def sync_stream_names
      case action_name
      when 'index' then board_stream_names
      when 'show' then show_stream_names
      end
    end

    # The board's own streams, plus the scoped project's, whose name the board renders. Workflow
    # edits get a stream of their own when the editor arrives.
    #
    # The organisation-wide board names a project on every card, so it listens to each project
    # using its workflow; a change to which projects those are signals the organisation's board
    # stream, which it already listens to (Projects::Command).
    def board_stream_names
      names = Sync::Streams.for_user(Current.user)
      if organisation_board?
        return names + organisation_board_projects.map { Sync::Streams.for_project(it.id) }
      end

      project = resolve_board_project
      project ? names + [Sync::Streams.for_project(project.id)] : names
    end

    # The card, plus its organisation and project — the page renders both of their names, so a
    # rename of either makes it stale.
    #
    # Named before the card is loaded, per the head-before-data rule, which is why this reads the
    # three ids on their own rather than using @resource: at this point in the filter chain there
    # is no @resource yet. One extra `pick` per card page view, against a primary key.
    #
    # The window between reading these ids and reading the heads is harmless. A card that moves to
    # another project in that gap means we read the old project's head — but the card's own stream
    # bumped for that same move, so the client refetches and picks up the new set.
    def show_stream_names
      ids = collection.where(id: params[:id]).pick(:id, :organisation_id, :project_id)
      return [Sync::Streams.for_record(params[:id])] if ids.nil?

      Sync::Streams.for_card_page_ids(*ids)
    end

    # A new card may also name the workflow it starts on (ADR 0004); the model checks it is one its
    # project uses.
    def creatable_params = params.expect card: [*writable_attrs, :starting_workflow_id]

    # Filtered against the values the form was rendered with, so submitting an untouched field is
    # not an instruction to write it. Without this, two people with the same card open overwrite
    # each other without touching the same field — see ControllerConcerns::FieldLevelWrites.
    #
    # Without the assignee, which Card::Assign writes (see `assigned_from_form?`), and without the
    # project, which Card::Relocate writes from the relocation page, because a project that does
    # not use the card's workflow means picking one of its workflows and a status (ADR 0004).
    # Status and closure are not permitted at all: Card::Move, Card::Close and Card::Reopen own
    # them.
    def updatable_params
      baseline_filtered(params.expect(card: writable_attrs)).except(:assignee_id, :project_id)
    end

    def writable_attrs = ::Card::EDITABLE_ATTRIBUTES
end
