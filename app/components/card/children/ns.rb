# frozen_string_literal: true

module Components
  # A parent's children, in the parent's own order, with how many of them are closed. Every
  # closure counts, whatever its outcome; a Done status alone does not.
  #
  # "Open only" hides the closed ones by CSS alone, so it works without the script and a live
  # refresh cannot undo it. The order cannot be changed meanwhile: a card would pass ones that are
  # not shown.
  #
  # With no children it renders nothing but still loads its assets, for the first child that a live
  # refresh adds.
  class Card::Children < Application
    # The one form every move button submits, by its `form` attribute.
    FORM_ID = 'reorder-children'

    register_element :card_children

    prop :card, ::Card
    # In child order, with their open blockers counted (Card.count_open_blockers), and loaded as
    # Card::LinkedCard asks.
    prop :children, _Array(::Card)

    def view_template
      return if @children.empty?

      section(id: 'children', class: :@base, tabindex: -1, data: { card_section: true },
              aria: { labelledby: 'children-title' }) do
        render_header
        progress(class: :@bar, value: closed_count, max: @children.size,
                 aria: { labelledby: 'children-progress' })
        reorderable? ? render_reorderable : render_list
        render_filter_notes
        render_actions
      end
    end

    private

      def closed_count = @closed_count ||= @children.count(&:closed?)
      def reorderable? = @children.many?

      def render_header
        header(data: { section_heading: true }) do
          h2(id: 'children-title') { I18n.t('cards.children.title') }
          p(id: 'children-progress', class: :@progress, data: { children_progress: true }) do
            I18n.t('cards.children.progress', closed: closed_count, total: @children.size)
          end
          label(class: :@filter) do
            input(type: 'checkbox', id: 'children-open-only',
                  aria: { describedby: ('children-reorder-paused' if reorderable?) })
            plain I18n.t('cards.children.open_only')
          end
        end
      end

      # Shown only while the filter is on.
      def render_filter_notes
        if closed_count == @children.size
          p(class: :@filter_note) { I18n.t('cards.children.all_closed') }
        end
        return if !reorderable?

        p(id: 'children-reorder-paused', class: :@filter_note) do
          I18n.t('cards.children.reorder_paused')
        end
      end

      def render_list
        ol(class: :@list) { @children.each { render_child(it) } }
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
            @children.each_with_index { |child, index| render_child(child, index:) }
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

      def render_child(child, index: nil)
        li(id: "child-#{child.id}", class: :@item,
           data: { child_id: child.id, title: child.title, closed: child.closed? }) do
          span(class: :@handle, aria: { hidden: 'true' }, data: { handle: true }) { '⠿' } if index
          render Components::Card::LinkedCard.new(child, blockers: true)
          render_steps(child, index) if index
        end
      end

      def render_steps(child, index)
        div(class: :@steps) do
          previous = @children[index - 1] if index.positive?
          render_step(child, 'up', '↑', name: 'before_card_id', neighbour: previous)
          render_step(child, 'down', '↓', name: 'after_card_id', neighbour: @children[index + 1])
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
