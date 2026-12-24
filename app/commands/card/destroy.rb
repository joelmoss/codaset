# frozen_string_literal: true

# Deletes a card. A parent's children stay, on their own, and a child's parent keeps the others.
# Each card left behind records the link it lost, since the deleted card's history goes with it.
#
# The whole family is locked together, as Card::SetParent locks it. The database would clear the
# children's parent by itself, but only after this card's lock, out of the one lock order.
class Card::Destroy < Card::Command
  include Card::Family

  prop :title_digest, String

  # Browsers convert newlines to CRLF on submission, even in hidden fields.
  def self.title_digest(card) = Digest::SHA256.hexdigest(card.title_in_database)

  def perform
    parent, children = lock_family
    refuse!(:renamed_before_delete) if self.class.title_digest(@card) != @title_digest
    children.each do |child|
      save_link(child, nil)
      record_link(child, 'remove_parent', @card)
    end
    record_link(parent, 'remove_child', @card) if parent
    @card.destroy!
  end

  private

    def lock_family
      parent = current_parent
      children = @card.children.to_a
      lock_in_order!(cards: [@card, parent, *children])
      # Linking a child locks this card, so the family can no longer change.
      if @card.parent_id != parent&.id || @card.children.ids.sort != children.map(&:id).sort
        refuse!(:family_changed)
      end
      [parent, children]
    rescue ActiveRecord::RecordNotFound
      raise if !::Card.exists?(@card.id)

      refuse!(:family_changed)
    end
end
