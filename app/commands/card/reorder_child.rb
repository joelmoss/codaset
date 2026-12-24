# frozen_string_literal: true

# Puts one of this card's children just before or just after another, in the parent's own order.
# That order is a preference: it is not a dependency, and it has nothing to do with where a card
# stands on a board. So it leaves board positions and the history alone.
#
# The parent and all its children are locked together (Card::Family), so two people reordering at
# once take turns, and the second places its card in the order the first left.
class Card::ReorderChild < Card::Command
  include Card::Family

  prop :child_id, String
  prop :before, _Nilable(String), default: nil
  prop :after, _Nilable(String), default: nil

  def perform
    children = in_child_order(lock_children)
    child = children.find { it.id == @child_id } || refuse!(:child_gone)
    children.delete(child)
    children.insert(place(children), child)

    number_children(children)
    nil
  end

  private

    def place(siblings)
      anchors = [@before, @after].compact_blank
      refuse!(:cannot_move_further) if anchors.empty?
      index = siblings.index { it.id == anchors.first } if anchors.one?
      refuse!(:anchor_moved) if index.nil?

      @before.present? ? index : index + 1
    end
end
