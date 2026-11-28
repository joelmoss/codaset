# frozen_string_literal: true

# Reopens a closed card. It changes nothing else: the card is where it was when it was closed.
class Card::Reopen < Command
  def initialize(card:, actor:)
    super()
    @card = card
    @actor = actor
  end

  def call
    return refused(:not_visible) if !visible?(@card, @actor)

    @card.with_lock do
      return refused(:not_closed) if !@card.closed?

      @card.update!(closed_at: nil, outcome: nil, closed_by: nil)
    end
    ok
  end
end
