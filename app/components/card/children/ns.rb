# frozen_string_literal: true

module Components
  # A parent's children, in the parent's own order, with how many of them are closed. Every
  # closure counts, whatever its outcome; a Done status alone does not. A card with no children is
  # offered some, unless it is a child itself, which says why not.
  class Card::Children < Application
    prop :card, ::Card

    def view_template
      section(class: :@base, aria: { labelledby: 'children-title' }) do
        header(class: :@header) do
          h2(id: 'children-title', class: :@title) { I18n.t('cards.children.title') }
          render_progress if children.any?
        end
        if @card.parent
          p(class: :@empty) { I18n.t('cards.children.is_a_child') }
        else
          render_children
          render_actions
        end
      end
    end

    private

      def render_progress
        p(class: :@progress, data: { children_progress: true }) do
          I18n.t('cards.children.progress', closed: children.count(&:closed?),
                                            total: children.size)
        end
      end

      def render_children
        return p(class: :@empty) { I18n.t('cards.children.empty') } if children.empty?

        ol(class: :@list) { children.each { render_child(it) } }
      end

      def render_actions
        div(class: :@actions) do
          { create: view_context.new_card_child_path(@card),
            add: view_context.search_card_children_path(@card) }.each do |key, href|
            a(href:, data: { variant_button: true, variant: 'quiet' }) do
              I18n.t(key, scope: 'cards.children')
            end
          end
        end
      end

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
