# frozen_string_literal: true

module Components
  # Marks a card in a list as a child, with a one-line link to its parent. Renders nothing for a
  # card without one. Lists preload `parent`; a parent is in its child's organisation, so whoever
  # can see the child can open it.
  class Card::ParentLink < Application
    prop :card, ::Card, :positional

    def view_template
      parent = @card.parent
      return if parent.nil?

      # Not draggable, so that dragging a board's card by this link drags the card.
      a(href: view_context.card_path(parent), class: :@base, draggable: 'false',
        title: parent.title, data: { parent_link: true },
        aria: { label: I18n.t('cards.parent.child_of_title', title: parent.title) }) do
        span(class: :@mark, aria: { hidden: 'true' }) { '↳' }
        span(class: :@title) { parent.title }
      end
    end
  end
end
