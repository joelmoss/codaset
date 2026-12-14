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
#   there is nothing to resume to (Card#resume_status).
# - **Card limits** count as Card::Move counts them (Card.counted_with), so a full column that
#   blocks is refused here exactly as the move would be.
class Card::Actions
  Action = Data.define(:verb, :status, :refusal, :current) do
    def allowed? = refusal.nil?
    def current? = current
    def reason = refusal&.message
  end

  def initialize(card, actor:)
    @card = card
    current = card.status
    return if card.closed? || current.nil?

    @rules = Workflow::Rules.new(current.workflow, actor:)
    @current = statuses.find { it.id == current.id }
  end

  def primary
    return @primary if defined?(@primary)

    @primary = resume || advance
  end

  def pauses
    @pauses ||= if @current&.in_progress?
                  statuses.select(&:waiting?).map { action(:pause, it) }
                else
                  []
                end
  end

  def moves
    @moves ||= open? ? statuses.map { action(:move, it) } : []
  end

  private

    def open? = !@current.nil?

    def resume
      return if !open?

      previous = @card.resume_status(current: @current)
      target = statuses.find { it.id == previous.id && it.in_progress? } if previous
      target && action(:resume, target)
    end

    def advance
      return if !open?

      candidates = statuses.drop(statuses.index(@current) + 1)
                           .reject { it.triage? || it.waiting? }
                           .map { action(:advance, it) }
      candidates.find(&:allowed?) || candidates.first
    end

    def action(verb, status)
      @refusals ||= @rules.refusals(@card, occupancy:, from: @current.id)
      Action.new(verb:, status:, refusal: @refusals[status.id], current: status == @current)
    end

    def statuses = @rules.live_statuses

    # Open cards per status, counted as a card limit counts them, this card left out.
    def occupancy
      Card.counted_with(@card).where.not(id: @card.id)
          .joins(:transitions).merge(Transition.most_recent)
          .group('transitions.to_state').count
    end
end
