# frozen_string_literal: true

# Kanban board with three columns (todo / doing / done) for one workflow phase.
# Cards are draggable; the WebComponent (ns.js) handles drop → PATCH /cards/:id.
# Card markup is inlined here per plan decision D1 — single caller, no extraction yet.
#
# ## Why every node carries an `id`
#
# Idiomorph matches old nodes to new ones by id. Without one it falls back to positional matching,
# which on a reordered board means every card is destroyed and recreated: focus lost, drag state
# lost, running transitions killed, and a view transition that animates nothing because the "same"
# card is a different element on both sides. The ids are what make a morph a move.
#
# States contain a colon (`dev:todo`), which is legal in an HTML id but has to be escaped in a CSS
# selector, so they are slugged. Ids are additive — `ns.js` still selects on the `data-*`
# attributes, which carry the unslugged values.
module Components
  class Kanban::Board < Application
    include Phlex::Rails::Helpers::Routes

    register_element :kanban_board
    register_element :kanban_column

    prop :phase,   String
    prop :columns, _Array(::CardsController::KanbanColumn)

    def view_template
      kanban_board(id: "kanban-#{slug(@phase)}", class: :@base,
                   data: { phase: @phase, update_url: '/cards' }) do
        @columns.each { |column| render_column(column) }
      end
    end

    private

      def slug(state) = state.tr(':', '_')

      def render_column(column)
        state = slug(column.state)

        kanban_column(id: "column-#{state}", class: :@column, data: { state: column.state },
                      'on-dragover': 'onDragOver', 'on-drop': 'onDrop') do
          header(class: :@column_header) do
            h2(class: :@column_title) { column.state.split(':').last }
            span(id: "count-#{state}", class: :@count) { count_label_for(column) }
          end

          div(id: "dropzone-#{state}", class: :@dropzone, data: { target: 'dropzone' }) do
            column.cards.each { |card| render_card(card) }
          end
        end
      end

      def render_card(card)
        article(
          id: "card-#{card.id}",
          class: :@card,
          draggable: 'true',
          data: { card_id: card.id, card_state: card.current_state },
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
