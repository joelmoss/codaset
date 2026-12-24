# frozen_string_literal: true

# Deletes a card. A parent's children stay, on their own, and a child's parent keeps the others.
# Each card left behind records the link it lost, since the deleted card's history goes with it.
#
# The whole family is locked together, as Card::SetParent locks it. The database would clear the
# children's parent by itself, but only after this card's lock, out of the one lock order.
class Card::Destroy < Card::Command
  include Card::Family

  prop :title_digest, String
  # Of the children the person was told would be left on their own. None given means none seen.
  prop :children_digest, _Nilable(String), default: nil

  # Browsers convert newlines to CRLF on submission, even in hidden fields.
  def self.title_digest(card) = Digest::SHA256.hexdigest(card.title_in_database)

  def self.children_digest(card) = digest_children(card.children.ids)

  def self.digest_children(ids)
    ids.empty? ? nil : Digest::SHA256.hexdigest(ids.sort.join(','))
  end

  def perform
    parent, children = lock_relatives
    refuse!(:renamed_before_delete) if self.class.title_digest(@card) != @title_digest
    seen = self.class.digest_children(children.map(&:id)) == @children_digest.presence
    refuse!(:children_changed_before_delete) if !seen
    children.each do |child|
      save_link(child, nil)
      record_link(child, 'remove_parent', @card)
    end
    record_link(parent, 'remove_child', @card) if parent
    @card.destroy!
  end

  private

    def lock_relatives
      parent = current_parent
      children = lock_children(parent:)
      refuse!(:family_changed) if @card.parent_id != parent&.id

      [parent, children]
    end
end
