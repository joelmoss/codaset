# frozen_string_literal: true

module Components
  # Another card, as a card's page lists it: its title, where it is, whether it is closed, and
  # whose it is. The list preloads `project` and `assignee`, and selects the status
  # (Card.with_current_status).
  class Card::LinkedCard < Application
    prop :card, ::Card, :positional

    def view_template
      a(href: view_context.card_path(@card), class: :@link) { @card.title }
      div(class: :@meta) do
        span(class: :@badge, data: { colour: @card.status_colour }) { @card.status_label }
        span(class: :@closed) { I18n.t('cards.children.closed') } if @card.closed?
        span { @card.project&.name || I18n.t('cards.parent.no_project') }
        span { @card.assignee&.email_address || I18n.t('cards.children.unassigned') }
      end
    end
  end
end
