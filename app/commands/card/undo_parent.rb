# frozen_string_literal: true

# Takes back a change of parent, run by Card::Undo: the card goes back under the parent it had, or
# under none, through Card::SetParent and so through its rules, and back to its place among the
# children there.
#
# `link` is how many times the card's parent had been changed once the action was done (ADR 0005).
# The Undo runs only while that is still the count, so nothing else that happened to the card stops
# it, and a card moved away and back since does.
#
# The place is given by the children it stood between, not by number: others may have joined, left
# or been reordered since. The number, `position`, is only for when neither is there any more.
class Card::UndoParent < Card::Command
  include Card::Family

  prop :link, _Nilable(Integer)
  prop :parent_id, _Nilable(String)
  prop :after_id, _Nilable(String)
  prop :before_id, _Nilable(String)
  prop :position, _Nilable(Integer)

  def perform
    parent = @parent_id && (::Card.find_by(id: @parent_id) || refuse!(:undo_parent_gone))
    # Every child there may be renumbered, so all are locked at once.
    siblings = in_child_order(lock_children(parent, others: [@card, current_parent]))
    refuse!(:undo_link_changed) if link_changes(@card) != @link

    adopt(Card::SetParent.call(card: @card, actor: @actor, parent:, undo: true))
    number_children(siblings.insert(place(siblings), @card)) if parent
    nil
  end

  private

    def place(siblings)
      ids = siblings.map(&:id)
      return ids.index(@after_id) + 1 if ids.include?(@after_id)
      return ids.index(@before_id) if ids.include?(@before_id)

      return 0 if @after_id.nil?

      siblings.index { it.child_position > @position.to_i } || ids.size
    end
end
