# frozen_string_literal: true

# Makes a card the child of another, moves it from one parent to another, or with a nil parent
# detaches it. Two levels only: a child has no children of its own. The parent may be in another
# project or on another workflow, but always in the card's organisation.
#
# The card and both parents are locked together, in the one order (LockOrder, ADR 0005). Every
# change to either end of a link takes the same locks, so two changes that would build a third
# level between them take turns, and the second is refused.
#
# Nothing about the card changes but its parent and its place among the children.
#
# A link is not a step in the card's position, so it leaves the history number alone and an Undo
# of a move survives it (CardEvent::HISTORY_ACTIONS).
class Card::SetParent < Card::Command
  include Card::Family

  prop :parent, _Nilable(::Card)
  # The parent the caller saw. When given, a card whose parent has changed since is left alone.
  prop? :original_parent_id, _Nilable(String)

  def perform
    former = lock_family
    return if @parent&.id == former&.id

    check_parent if @parent
    save_link(@card, @parent)
    record_parent_change(@card, from: former, to: @parent)
  end

  private

    # Answers the parent the card has now, locked with the card and the parent it is to have.
    def lock_family
      former = current_parent
      begin
        lock_in_order!(cards: [@card, @parent, former])
      rescue ActiveRecord::RecordNotFound
        raise if !::Card.exists?(@card.id)

        refuse!(@parent && !::Card.exists?(@parent.id) ? :parent_missing : :parent_changed)
      end
      refuse!(:parent_changed) if @card.parent_id != former&.id || !seen_by_caller?
      former
    end

    def seen_by_caller?
      Literal::Undefined.equal?(@original_parent_id) || @original_parent_id == @card.parent_id
    end

    def check_parent
      refuse!(:parent_missing) if @actor.organisation_ids.exclude?(@parent.organisation_id)
      refuse!(:parent_is_itself) if @parent.id == @card.id
      if @parent.organisation_id != @card.organisation_id
        refuse!(:parent_elsewhere, parent: short(@parent))
      end
      refuse!(:parent_is_a_child, parent: short(@parent)) if @parent.parent_id
      refuse!(:parent_has_children) if @card.children.exists?
    end
end
