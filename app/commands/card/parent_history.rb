# frozen_string_literal: true

# Records a change of parent on every card it touches: the child, the parent it leaves and the
# parent it joins. Each entry keeps the other card's title by value, so the history still reads
# once that card is deleted.
module Card::ParentHistory
  private

    def record_parent_change(child, from:, to:)
      record_link(child, to ? 'set_parent' : 'remove_parent', to || from, former: to && from)
      record_link(from, 'remove_child', child) if from
      record_link(to, 'add_child', child) if to
    end

    def record_link(card, action, other, former: nil)
      details = { other_card_id: other.id, other_card_title: other.title }
      if former
        details[:former_parent_id] = former.id
        details[:former_parent_title] = former.title
      end
      card.events.create!(action:, actor: @actor, details:)
    end
end
