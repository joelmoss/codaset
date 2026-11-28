# frozen_string_literal: true

# Reopens a closed card. It changes nothing else: the card is where it was when it was closed.
class Card::Reopen < Card::Command
  def perform
    @card.lock!
    refuse!(:not_closed) if !@card.closed?

    @card.update!(closed_at: nil, outcome: nil, closed_by: nil)
  end
end
