# frozen_string_literal: true

# Kanban board with three columns (todo / doing / done) for one workflow phase.
# Cards are draggable; the WebComponent (ns.js) handles drop → PATCH /cards/:id.
# Card markup is inlined here per plan decision D1 — single caller, no extraction yet.
module Components
  class Kanban::Board < Application
    include Phlex::Rails::Helpers::Routes

    register_element :kanban_board
    register_element :kanban_column

    prop :phase,   String
    prop :columns, _Array(::CardsController::KanbanColumn)

    def view_template
      kanban_board(class: :@base, data: { phase: @phase, update_url: '/cards' }) do
        @columns.each { |column| render_column(column) }
      end
    end

    private

      def render_column(column)
        kanban_column(class: :@column, data: { state: column.state },
                      'on-dragover': 'onDragOver', 'on-drop': 'onDrop') do
          header(class: :@column_header) do
            h2(class: :@column_title) { column.state.split(':').last }
            span(class: :@count) { count_label_for(column) }
          end

          div(class: :@dropzone, data: { target: 'dropzone' }) do
            column.cards.each { |card| render_card(card) }
          end
        end
      end

      def render_card(card)
        article(
          class: :@card,
          draggable: 'true',
          data: { card_id: card.id, card_state: card.kanban_state },
          'on-dragstart': 'onDragStart',
          'on-dragend': 'onDragEnd'
        ) do
          div(class: :@card_head) do
            if card.type.present?
              span(class: :@card_type_icon, data: { type: card.type },
                   aria: { label: "Type: #{card.type}" }, title: card.type)
            end
            h3(class: :@card_title) do
              a(href: card_path(card), class: :@card_link, draggable: 'false') { card.title }
            end
          end
          p(class: :@card_desc) { card.description } if card.description.present?
        end
      end

      def count_label_for(column)
        if column.total > column.cards.size
          "#{column.cards.size} of #{column.total}"
        else
          column.total.to_s
        end
      end
  end
end
