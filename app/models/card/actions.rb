# frozen_string_literal: true

# What the card panel offers one viewer, and why anything it offers is refused (ADR 0003: the
# rules run on the server, and each reason is rendered into the page). The view only draws it.
#
#   panel = Card::Actions.new(card, actor: Current.user)
#   panel.primary  # => Resume or Advance, or nil when there is neither
#   panel.pauses   # => one per Waiting status, for an In progress card
#   panel.moves    # => one per live status, in board order, the current one marked
#
# Each is an Action naming its status and, when the viewer may not make that move, the rules'
# refused result. A closed card offers no moves at all: reopening comes first.
#
# - **Advance** is the next status in board order that is not Triage or Waiting and that the card
#   may move to (ADR 0004). When there are such statuses but the card may move to none of them,
#   Advance is still offered, refused with the nearest one's reason, so the panel says why rather
#   than silently dropping the button. With no such status at all, there is no Advance.
# - **Resume** returns a Waiting card to the In progress status it was paused from, and stands in
#   for Advance. A Resume the rules refuse is shown refused; it falls back to Advance only when
#   there is nothing to resume to.
# - **Card limits** count as Card::Move counts them (Card.counted_with), so a full column that
#   blocks is refused here exactly as the move would be.
class Card::Actions
  Action = Data.define(:verb, :status, :result, :current) do
    def refusal = result&.refused? ? result : nil
    def allowed? = refusal.nil?
    def current? = current
    def reason = refusal&.message
  end

  def initialize(card, actor:)
    @card = card
    @actor = actor
    return if card.closed?

    # Read both ends of the last move together. A later move must not change where Resume goes.
    current_id, previous_id = card.transitions.reorder(sort_key: :desc).limit(2).pluck(:to_state)
    current = current_id ? Status.find_by(id: current_id) : card.status
    return if current.nil?

    @rules = Workflow::Rules.new(current.workflow, actor:)
    @current = statuses.find { it.id == current.id }
    return if !@current&.waiting?

    @resume_target = statuses.find { it.id == previous_id && it.in_progress? }
  end

  def primary
    return @primary if defined?(@primary)

    @primary = @resume_target ? action(:resume, @resume_target) : advance
  end

  def pauses
    @pauses ||= if @current&.in_progress?
                  statuses.select(&:waiting?).map { action(:pause, it) }
                else
                  []
                end
  end

  def moves
    @moves ||= live_source? ? statuses.map { action(:move, it) } : []
  end

  # Whether a person has to review it first (Card::Confirmable), which the commands decide again.
  def needs_confirmation?(action)
    return false if !action.allowed? || action.current?
    return open_children? if action.verb == :close

    status = action.status || @card.status
    starts = status.in_progress? && (@card.closed? || !@card.status.in_progress?)
    closes = action.verb != :reopen && !status.arrival_outcome.nil?
    (starts && @card.open_blocker_count.positive?) || (closes && open_children?)
  end

  def closure
    if @card.closed?
      status = @card.status
      rules = Workflow::Rules.new(@card.workflow, actor: @actor)
      result = rules.check_limit(status, occupancy: occupancy.fetch(status.id, 0))
      Action.new(verb: :reopen, status: nil, result:, current: false)
    elsif @card.workflow.outcomes.active.exists?
      Action.new(verb: :close, status: nil, result: nil, current: false)
    end
  end

  private

    def open_children?
      return @open_children if defined?(@open_children)

      @open_children = @card.children.unclosed.exists?
    end

    def live_source? = !@current.nil?

    def advance
      return if !live_source?

      candidates = statuses.drop(statuses.index(@current) + 1)
                           .reject { it.triage? || it.waiting? }
                           .map { action(:advance, it) }
      candidates.find(&:allowed?) || candidates.first
    end

    def action(verb, status)
      @decisions ||= @rules.decisions(@card, occupancy:, from: @current.id)
      Action.new(verb:, status:, result: @decisions[status.id], current: status == @current)
    end

    def statuses = @rules.live_statuses

    # Open cards per status, counted as a card limit counts them, this card left out.
    def occupancy
      Card.counted_with(@card).where.not(id: @card.id)
          .joins(:transitions).merge(Transition.most_recent)
          .group('transitions.to_state').count
    end
end
