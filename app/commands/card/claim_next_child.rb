# frozen_string_literal: true

# Assigns a child of this card to the actor, but only while it is still the one Card::NextChild
# would choose for the same request. If anything has changed that, the claim is refused: the caller
# looks again rather than being handed a card it did not ask for.
#
# The parent and all its children are locked together (Card::Family), so nobody can take, close,
# move, block or reorder one meanwhile, and of two callers claiming at once the second finds the
# card assigned. Claiming starts nothing. That is a move of its own, which asks the rules and the
# blockers again.
class Card::ClaimNextChild < Card::Command
  include Card::Family

  prop :child_id, String
  prop :eligible, _Array(Hash)

  def perform
    child = lock_children.find { it.id == @child_id } || refuse!(:child_gone)
    chosen = Card::NextChild.new(@card, actor: @actor, eligible: @eligible).card
    refuse!(:next_child_changed) if chosen&.id != child.id

    adopt(Card::Assign.call(card: child, actor: @actor, assignee: @actor,
                            original_assignee_id: nil))
    child
  end
end
