# frozen_string_literal: true

# What the commands that change a card's parent or children share (Card::SetParent, Card::Destroy,
# Card::ReorderChild and Card::UndoParent) and its links to other cards (Card::Linking): finding and
# locking the family as the database has it, saving the link, and recording the change on every
# card it touches. Card::ClaimNextChild uses only the locks.
#
# Each entry keeps the other card's title by value, so the history still reads once that card is
# deleted.
module Card::Family
  # Titles have no limit, and a message naming one goes through the session cookie. An imported one
  # can hold line breaks, which must not start a line of their own in what an agent reads.
  TITLE_IN_MESSAGE = 120

  private

    # Not from the card in hand, which may have been read before somebody else changed it. Read
    # before the locks are taken; the caller checks it again under them.
    def current_parent = ::Card.joins(:children).find_by(children: { id: @card.id })

    # Locks several cards at once, behind the statuses they stand in. A drop renumbers its column in
    # board order holding only the column, so a family locked without it could each hold a card the
    # other wants (ADR 0005). One moved to another column meanwhile refuses the command.
    def lock_family(*cards)
      cards = cards.compact
      cards = cards.uniq(&:id)
      moves = ::Transition.most_recent.where(stateable_type: 'Card', stateable_id: cards)
      statuses = ::Status.where(id: moves.pluck(:to_state)).to_a
      lock_in_order!(statuses:, cards:)
      ids = statuses.map(&:id)
      refuse!(:family_changed) if cards.any? { ids.exclude?(it.current_state) }
    end

    # Locks a parent with its children, and `others` beside them, and answers the children. Giving a
    # card a child locks that card, so once it is held the children can no longer change, and any
    # that did meanwhile refuse the command.
    def lock_children(parent = @card, others: [])
      children = parent ? parent.children.to_a : []
      lock_family(parent, *others, *children)
      changed = parent && parent.children.ids.sort != children.map(&:id).sort
      changed ? refuse!(:family_changed) : children
    rescue ActiveRecord::RecordNotFound
      raise if !::Card.exists?(@card.id)

      refuse!(:family_changed)
    end

    # Saved without validations, as Projects::Destroy saves a detached card: the rules of a link are
    # the command's, and a rule about something else, such as an assignee who has left the
    # organisation, must not stop it. A new child goes last.
    def save_link(child, parent)
      child.parent = parent
      child.child_position = parent && ((parent.children.maximum(:child_position) || 0) + 1)
      child.save!(validate: false)
    end

    def in_child_order(children) = children.sort_by { [it.child_position, it.id] }

    # Numbers the children from one in the order given. All of them are locked by the caller, and
    # saved without validations, as a link is. A card's own edit time is not about its siblings.
    def number_children(children)
      children.each.with_index(1) do |child, position|
        next if child.child_position == position

        child.child_position = position
        child.save!(validate: false, touch: false)
      end
    end

    # Counted under the card's lock, and never fewer: its activity is only ever added to.
    def link_changes(child) = child.events.where(action: %w[set_parent remove_parent]).count

    def record_parent_change(child, from:, to:, undo: false)
      record_link(from, 'remove_child', child, undo:) if from
      record_link(to, 'add_child', child, undo:) if to
      record_link(child, to ? 'set_parent' : 'remove_parent', to || from, former: to && from, undo:)
    end

    def record_link(card, action, other, former: nil, undo: false)
      details = { other_card_id: other.id, other_card_title: other.title }
      if former
        details[:former_parent_id] = former.id
        details[:former_parent_title] = former.title
      end
      details[:undo] = true if undo
      card.events.create!(action:, actor: @actor, details:)
    end

    def short(card) = card.title.squish.truncate(TITLE_IN_MESSAGE)
end
