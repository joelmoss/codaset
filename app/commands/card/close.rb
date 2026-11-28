# frozen_string_literal: true

# Closes a card with one of its workflow's outcomes. Closing is orthogonal to position: the card
# keeps its status, and Card::Reopen restores it exactly as it was.
class Card::Close < Command
  def initialize(card:, outcome:, actor:)
    super()
    @card = card
    @outcome = outcome
    @actor = actor
  end

  def call
    return refused(:not_visible) if !visible?(@card, @actor)

    @card.with_lock do
      return refused(:already_closed) if @card.closed?
      return refused(:outcome_unavailable) if !available?

      @card.update!(closed_at: Time.current, outcome: @outcome, closed_by: @actor)
    end
    ok
  end

  private

    def available?
      @outcome.is_a?(Outcome) && @outcome.workflow_id == @card.workflow.id &&
        @outcome.archived_at.nil?
    end
end
