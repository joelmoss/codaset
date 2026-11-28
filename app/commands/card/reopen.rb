# frozen_string_literal: true

# Reopens a closed card. It changes nothing else: the card is where it was when it was closed.
# Recorded in the card's history (CardEvent) with what it had been closed as, as an undo when
# Card::Undo ran it.
class Card::Reopen < Card::Command
  prop :undo, _Boolean, default: false

  def perform
    @card.lock!
    refuse!(:not_closed) if !@card.closed?

    @card.record_event!('reopen', actor_id: @actor.id, **(@undo ? { undo: true } : {}))
    @card.update!(closed_at: nil, outcome: nil, closed_by: nil)
  end
end
