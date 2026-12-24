# frozen_string_literal: true

# Takes away the "Related to" link between two cards, from either one. Any parent link or dependency
# between them stays.
class Card::RemoveRelated < Card::Command
  include Card::Linking

  LINK_ACTIONS = Card::AddRelated::LINK_ACTIONS

  prop :related, ::Card

  def perform
    lock_both
    link = CardRelation.between(@card, @related)
    refuse!(:not_related, card: short(@related)) if link.nil?

    link.destroy!
    record_change('remove_related', 'remove_related')
  end

  private

    def other = @related
end
