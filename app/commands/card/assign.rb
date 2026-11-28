# frozen_string_literal: true

# Assigns a card to a member of its organisation, or unassigns it with nil. An assignee can change
# what a card may move to (a status can require one), so the save's signal is what refreshes the
# moves every open board has rendered for it.
class Card::Assign < Command
  def initialize(card:, assignee:, actor:)
    super()
    @card = card
    @assignee = assignee
    @actor = actor
  end

  def call
    return refused(:not_visible) if !visible?(@card, @actor)
    if @assignee&.organisation_ids&.exclude?(@card.organisation_id)
      return refused(:not_a_member, person: @assignee.email_address)
    end

    @card.with_lock { @card.update!(assignee: @assignee) }
    ok
  end
end
