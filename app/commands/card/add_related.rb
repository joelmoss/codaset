# frozen_string_literal: true

# Links two cards of one organisation for context. From either end it is the same link, so adding it
# again, or its reverse, is refused, and both cards are locked, so two people adding it at once make
# one.
class Card::AddRelated < Card::Command
  include Card::Linking

  LINK_ACTIONS = %w[add_related remove_related].freeze

  prop :related, ::Card

  def perform
    lock_both
    refuse!(:related_to_itself) if @related.id == @card.id
    if @related.organisation_id != @card.organisation_id
      refuse!(:linked_card_elsewhere, card: short(@related))
    end
    refuse!(:already_related, card: short(@related)) if CardRelation.between(@card, @related)

    CardRelation.link!(@card, @related)
    record_change('add_related', 'add_related')
  end

  private

    def other = @related
end
