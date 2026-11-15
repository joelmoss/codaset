# frozen_string_literal: true

# Kanban board with four columns (todo / doing / paused / done) for one pipeline.
# Cards are draggable; the WebComponent (ns.js) handles drop → PATCH /cards/:id.
#
# A drag changes the lane and order, keeping the pipeline. The PATCH carries `card[state]` and
# a destination anchor. `Card#pipeline_id` reads through to its current transition when nothing
# was assigned, so the column does not need to know a pipeline id.
#
# `data-lane-graph` is Card::LANE_GRAPH, so the client can refuse a drop the server would refuse
# anyway — see ns.js#onDragOver. It rides on the BOARD rather than on each card because ns.js
# updates `data-card-state` optimistically on drop: a per-card copy of that card's row would then
# describe the lane the card just left, and the very next drag would consult the wrong row.
# Card markup is inlined here per plan decision D1 — single caller, no extraction yet.
#
# ## Why every node carries an `id`
#
# The morph (Morphlex) matches old nodes to new ones by id. Without one it falls back to matching
# by tag in order, which on a reordered board means cards are destroyed and recreated: focus lost,
# drag state lost, running transitions killed, and a view transition that animates nothing because
# the "same" card is a different element on both sides. The ids are what make a morph a move.
#
# Lane names are plain words, so they need no slugging. Ids are additive — `ns.js` selects on the
# `data-*` attributes.
module Components
  class Kanban::Board < Application
    include Phlex::Rails::Helpers::Routes

    register_element :kanban_board
    register_element :kanban_column

    prop :pipeline, _Nilable(::Pipeline)
    prop :columns, _Array(::CardsController::KanbanColumn)

    def view_template
      kanban_board(id: "kanban-#{@pipeline&.id}", class: :@base,
                   data: { pipeline_id: @pipeline&.id, update_url: '/cards',
                           lane_graph: ::Card::LANE_GRAPH.to_json }) do
        @columns.each { |column| render_column(column) }
      end
    end

    private

      def render_column(column)
        lane = column.lane

        kanban_column(id: "column-#{lane}", class: :@column, data: { state: lane },
                      'on-dragover': 'onDragOver', 'on-drop': 'onDrop') do
          header(class: :@column_header) do
            h2(class: :@column_title) { lane }
            span(id: "count-#{lane}", class: :@count) { count_label_for(column) }
          end

          # `data-sync-scroll` because the lane scrolls its own cards now: a morph that rebuilds
          # the column would otherwise drop whoever is reading it back to the top. It is the
          # `id` alongside it that lets the scroll be restored — see morph.js#captureScroll.
          div(id: "dropzone-#{lane}", class: :@dropzone,
              data: { target: 'dropzone', sync_scroll: true }) do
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
