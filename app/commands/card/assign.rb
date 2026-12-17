# frozen_string_literal: true

# Assigns a card to a member of its organisation, or unassigns it with nil. An assignee can change
# what a card may move to (a status can require one), so the save's signal is what refreshes the
# moves every open board has rendered for it.
class Card::Assign < Card::Command
  prop :assignee, _Nilable(::User)
  prop? :original_assignee_id, _Nilable(String)

  def perform
    lock_in_order!(cards: [@card])
    conditional = !Literal::Undefined.equal?(@original_assignee_id)
    refuse!(:conflict) if conditional && @card.assignee_id != @original_assignee_id

    if @assignee&.organisation_ids&.exclude?(@card.organisation_id)
      refuse!(:not_a_member, person: @assignee.email_address)
    end

    @card.update!(assignee: @assignee).tap do
      record_activity('assign') if @card.saved_change_to_assignee_id?
    end
  end
end
