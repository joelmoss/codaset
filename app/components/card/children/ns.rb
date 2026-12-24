# frozen_string_literal: true

module Components
  # A parent's children, in the parent's own order, with how many of them are closed. Every
  # closure counts, whatever its outcome; a Done status alone does not. Nothing at all for a card
  # with no children.
  class Card::Children < Application
    prop :card, ::Card

    def view_template
      return if children.empty?

      section(class: :@base, aria: { labelledby: 'children-title' }) do
        header(class: :@header) do
          h2(id: 'children-title', class: :@title) { I18n.t('cards.children.title') }
          p(class: :@progress, data: { children_progress: true }) do
            I18n.t('cards.children.progress', closed: children.count(&:closed?),
                                              total: children.size)
          end
        end
        ol(class: :@list) { children.each { render_child(it) } }
      end
    end

    private

      def children
        @children ||= @card.children.in_child_order.with_current_status
                           .preload(:project, :assignee).to_a
      end

      def render_child(child)
        li(class: :@item, data: { child_id: child.id, closed: child.closed? }) do
          a(href: view_context.card_path(child), class: :@link) { child.title }
          div(class: :@meta) do
            span(class: :@badge, data: { colour: child.status_colour }) { child.status_label }
            span(class: :@closed) { I18n.t('cards.children.closed') } if child.closed?
            span { child.project&.name || I18n.t('cards.parent.no_project') }
            span do
              child.assignee&.email_address || I18n.t('cards.children.unassigned')
            end
          end
        end
      end
  end
end
