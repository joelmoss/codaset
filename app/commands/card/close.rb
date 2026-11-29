# frozen_string_literal: true

# Closes a card with one of its workflow's outcomes. Closing is orthogonal to position: the card
# keeps its status, and Card::Reopen restores it exactly as it was. Recorded in the card's history
# (CardEvent), as an undo when Card::Undo ran it.
class Card::Close < Card::Command
  prop :outcome, _Nilable(::Outcome)
  prop :undo, _Boolean, default: false

  def perform
    lock_in_order!(cards: [@card])
    refuse!(:already_closed) if @card.closed?
    refuse!(:outcome_unavailable) if !available?

    @card.update!(closed_at: Time.current, outcome: @outcome, closed_by: @actor)
    @card.record_event!('close', actor_id: @actor.id, **(@undo ? { undo: true } : {}))
    undo_token('close')
  end

  private

    def available?
      @outcome && @outcome.workflow_id == @card.workflow.id && @outcome.archived_at.nil?
    end
end
