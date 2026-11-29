# frozen_string_literal: true

# Assigns a card to a member of its organisation, or unassigns it with nil. An assignee can change
# what a card may move to (a status can require one), so the save's signal is what refreshes the
# moves every open board has rendered for it.
class Card::Assign < Card::Command
  prop :assignee, _Nilable(::User)

  def perform
    if @assignee&.organisation_ids&.exclude?(@card.organisation_id)
      refuse!(:not_a_member, person: @assignee.email_address)
    end

    lock_in_order!(cards: [@card])
    @card.update!(assignee: @assignee)
  end
end
