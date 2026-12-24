# frozen_string_literal: true

module Components
  # A parent's children, in the parent's own order, with how many of them are closed. Every
  # closure counts, whatever its outcome; a Done status alone does not. A card with no children is
  # offered some, unless it is a child itself, which says why not.
  class Card::Children < Application
    # The one form every move button submits, by its `form` attribute.
    FORM_ID = 'reorder-children'

    register_element :card_children

    prop :card, ::Card

    def view_template
      section(id: 'children', class: :@base, aria: { labelledby: 'children-title' }) do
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

        return ol(class: :@list) { children.each { render_child(it) } } if children.one?

        render_reorderable
      end

      # Dragged by its handle, or moved a place at a time by the buttons, which are what a keyboard
      # or a screen reader uses and which work without the script.
      def render_reorderable
        messages = %w[moved cancelled failed].index_with { I18n.t(it, scope: 'cards.children') }
        card_children(data: messages, class: :@reorderable) do
          form(id: FORM_ID, action: view_context.card_path(@card), method: 'post', hidden: true,
               'on-submit': 'onStep') do
            input(type: 'hidden', name: '_method', value: 'patch')
            input(type: 'hidden', name: 'authenticity_token',
                  value: view_context.form_authenticity_token)
          end
          ol(class: :@list, data: { target: 'list' }) do
            children.each_with_index { |child, index| render_child(child, index:) }
          end
          # Kept out of the live refresh, which would empty it before it is read out.
          p(id: 'children-status', role: 'status', class: :@visually_hidden,
            data: { target: 'status', sync_preserve: true })
        end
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

      def render_child(child, index: nil)
        li(id: "child-#{child.id}", class: :@item,
           data: { child_id: child.id, title: child.title, closed: child.closed? }) do
          span(class: :@handle, aria: { hidden: 'true' }, data: { handle: true }) { '⠿' } if index
          a(href: view_context.card_path(child), class: :@link) { child.title }
          div(class: :@meta) do
            span(class: :@badge, data: { colour: child.status_colour }) { child.status_label }
            span(class: :@closed) { I18n.t('cards.children.closed') } if child.closed?
            span { child.project&.name || I18n.t('cards.parent.no_project') }
            span do
              child.assignee&.email_address || I18n.t('cards.children.unassigned')
            end
          end
          render_steps(child, index) if index
        end
      end

      def render_steps(child, index)
        div(class: :@steps) do
          previous = children[index - 1] if index.positive?
          render_step(child, 'up', '↑', name: 'before_card_id', neighbour: previous)
          render_step(child, 'down', '↓', name: 'after_card_id', neighbour: children[index + 1])
        end
      end

      # aria-disabled at either end, not disabled, so a card moved there keeps the focus.
      def render_step(child, direction, arrow, name:, neighbour:)
        button(type: 'submit', id: "move-#{direction}-#{child.id}", form: FORM_ID, name:,
               value: neighbour&.id, data: { variant: 'quiet', direction: },
               formaction: view_context.reorder_card_child_path(@card, child),
               aria: { label: I18n.t(direction, scope: 'cards.children', child: child.title),
                       disabled: ('true' if neighbour.nil?) }) { arrow }
      end
  end
end
