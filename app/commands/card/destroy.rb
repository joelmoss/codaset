# frozen_string_literal: true

# Deletes a card. A parent's children stay, on their own, and a child's parent keeps the others. The
# cards it blocked, was blocked by or was related to lose only that link.
# Each card left behind records the link it lost, since the deleted card's history goes with it.
#
# The whole family is locked together, as Card::SetParent locks it. The database would clear the
# children's parent by itself, but only after this card's lock, out of the one lock order.
class Card::Destroy < Card::Command
  include Card::Family

  prop :title_digest, String
  # Of the children the person was told would be left on their own. None given means none seen.
  prop :children_digest, _Nilable(String), default: nil

  # Of the cards the person was told would no longer be blocked.
  prop :unblocked_digest, _Nilable(String), default: nil

  # Browsers convert newlines to CRLF on submission, even in hidden fields.
  def self.title_digest(card) = Digest::SHA256.hexdigest(card.title_in_database)

  def self.children_digest(card) = digest_ids(card.children.ids)

  # The cards that wait for this one and for nothing else, closed ones too: reopened, they would no
  # longer be blocked.
  def self.unblocks(card)
    return ::Card.none if card.closed?

    waiting = CardDependency.open.where.not(blocker_id: card.id)
    card.blocked_cards.where.not(id: waiting.select(:blocked_id))
  end

  def self.unblocked_digest(card) = digest_ids(unblocks(card).ids)

  def self.digest_ids(ids)
    ids.empty? ? nil : Card::Confirmation.digest(ids)
  end

  def perform
    parent, children = lock_relatives
    refuse!(:renamed_before_delete) if self.class.title_digest(@card) != @title_digest
    seen = self.class.digest_ids(children.map(&:id)) == @children_digest.presence
    refuse!(:children_changed_before_delete) if !seen
    if self.class.unblocked_digest(@card) != @unblocked_digest.presence
      refuse!(:unblocked_changed_before_delete)
    end
    children.each do |child|
      save_link(child, nil)
      record_link(child, 'remove_parent', @card)
    end
    record_link(parent, 'remove_child', @card) if parent
    remove_links
    @card.destroy!
  end

  private

    # Before the card goes, so that the other cards' pages hear of it.
    def remove_links
      @card.blocked_links.includes(:blocked).find_each do |link|
        record_link(link.blocked, 'remove_blocker', @card)
        link.destroy!
      end
      @card.blocker_links.includes(:blocker).find_each do |link|
        record_link(link.blocker, 'remove_blocked', @card)
        link.destroy!
      end
      CardRelation.of(@card.id).includes(:first, :second).find_each do |link|
        record_link(link.other(@card), 'remove_related', @card)
        link.destroy!
      end
    end

    # A card joins a family or a dependency only under this card's lock, so what was read before it
    # is checked again once it is held.
    def lock_relatives
      parent = current_parent
      linked = linked_cards
      children = lock_children(others: [parent, *linked])
      refuse!(:family_changed) if @card.parent_id != parent&.id
      refuse!(:family_changed) if linked_cards.map(&:id).sort != linked.map(&:id).sort

      [parent, children]
    end

    def linked_cards
      related = CardRelation.of(@card.id).includes(:first, :second).map { it.other(@card) }
      @card.blockers.reload.to_a | @card.blocked_cards.reload.to_a | related
    end
end
