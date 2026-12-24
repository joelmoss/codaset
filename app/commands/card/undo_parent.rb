# frozen_string_literal: true

# Takes back a change of parent, run by Card::Undo: the card goes back under the parent it had, or
# under none, through Card::SetParent and so through its rules, and back to its place among the
# children there.
#
# `link` is the entry the change left in the card's activity. The Undo runs only while that is still
# the last one about its parent (ADR 0005), so nothing else that happened to the card stops it, and
# a card moved away and back since does.
#
# The place is given by the children it stood between, not by number: others may have joined, left
# or been reordered since. When neither is there any more it goes last.
class Card::UndoParent < Card::Command
  include Card::Family

  prop :link, _Nilable(String)
  prop :parent_id, _Nilable(String)
  prop :after_id, _Nilable(String)
  prop :before_id, _Nilable(String)

  def perform
    parent = @parent_id && (::Card.find_by(id: @parent_id) || refuse!(:undo_parent_gone))
    siblings = lock_with_siblings(parent)
    refuse!(:undo_link_changed) if @link.nil? || last_link != @link

    adopt(Card::SetParent.call(card: @card, actor: @actor, parent:, undo: true))
    number_children(siblings.insert(place(siblings), @card)) if parent
    nil
  end

  private

    # Every child of the parent it goes back to may be renumbered, so all are locked at once. Once
    # the parent is held no more can join.
    def lock_with_siblings(parent)
      siblings = parent.nil? ? [] : parent.children.to_a
      lock_family(@card, current_parent, parent, *siblings)
      refuse!(:family_changed) if parent && parent.children.ids.sort != siblings.map(&:id).sort
      in_child_order(siblings)
    rescue ActiveRecord::RecordNotFound
      raise if !::Card.exists?(@card.id)

      refuse!(:family_changed)
    end

    def last_link
      @card.events.where(action: %w[set_parent remove_parent]).oldest_first.last&.id
    end

    def place(siblings)
      ids = siblings.map(&:id)
      return ids.index(@after_id) + 1 if ids.include?(@after_id)
      return ids.index(@before_id) if ids.include?(@before_id)

      @after_id.nil? ? 0 : ids.size
    end
end
