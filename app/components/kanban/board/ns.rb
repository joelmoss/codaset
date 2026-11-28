# frozen_string_literal: true

# Kanban board for one workflow: one column per status, in board order, grouped under their
# stages. Cards are draggable; the WebComponent (ns.js) handles drop → PATCH /cards/:id.
#
# A drag changes the status and order through the move command: a PATCH to `/cards/:id/move`
# carrying `status_id` (the destination) and a destination anchor. See Card::Move.
#
# Movement is free for now, so every column accepts every card and the board carries no rules.
# Restricted movement and entry rules will render each card's refused statuses into the page, per
# ADR 0003, and the client will read them from there.
#
# ## Stages
#
# A stage only groups. A staged board has two rows: above each column sits a stage cell, which
# names the stage over the first column of a run of consecutive statuses in it and continues its
# rule over the rest. The board's `grid-auto-flow: column` places each cell above the column after
# it, so nothing is positioned by an inline style — the app's CSP refuses those. A workflow with no
# stages renders no stage row at all.
#
# ## Why every node carries an `id`
#
# The morph (Morphlex) matches old nodes to new ones by id. Without one it falls back to matching
# by tag in order, which on a reordered board means cards are destroyed and recreated: focus lost,
# drag state lost, running transitions killed, and a view transition that animates nothing because
# the "same" card is a different element on both sides. The ids are what make a morph a move.
#
# Columns are keyed on the status id, never its name, so a rename relabels a column rather than
# replacing it. Ids are additive — `ns.js` selects on the `data-*` attributes.
module Components
  class Kanban::Board < Application
    include Phlex::Rails::Helpers::Routes

    register_element :kanban_board
    register_element :kanban_column

    prop :workflow, ::Workflow
    prop :columns, _Array(::CardsController::KanbanColumn)

    def view_template
      staged = @columns.any? { it.status.stage_id }

      kanban_board(id: "kanban-#{@workflow.id}", class: :@base,
                   data: { workflow_id: @workflow.id, update_url: '/cards', staged: }) do
        statuses = @columns.map(&:status)
        @columns.each_with_index do |column, index|
          if staged
            previous = statuses[index - 1] if index.positive?
            render_stage_cell(column.status, previous, statuses[index + 1])
          end
          render_column(column)
        end
      end
    end

    private

      # The cell above one column. Names the stage over the first column of a run, and draws the
      # stage's rule on to the next column when that one is in the same stage too.
      def render_stage_cell(status, previous, following)
        stage = status.stage
        first = stage && previous&.stage_id != stage.id
        continues = stage && following && following.stage_id == stage.id

        div(id: "stage-cell-#{status.id}", class: :@stage,
            data: { stage: stage&.id, continues: continues || nil }) do
          h2(class: :@stage_title) { stage.name } if first
        end
      end

      def render_column(column)
        status = column.status

        kanban_column(id: "column-#{status.id}", class: :@column, data: { state: status.id },
                      'on-dragover': 'onDragOver', 'on-drop': 'onDrop') do
          header(class: :@column_header) do
            h3(class: :@column_title) do
              span(class: :@swatch, data: { colour: status.colour },
                   aria: { hidden: true })
              plain status.name
            end
            span(id: "count-#{status.id}", class: :@count) { count_label_for(column) }
          end

          # `data-sync-scroll` because the column scrolls its own cards: a morph that rebuilds it
          # would otherwise drop whoever is reading it back to the top. It is the `id` alongside it
          # that lets the scroll be restored — see morph.js#captureScroll.
          div(id: "dropzone-#{status.id}", class: :@dropzone,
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
            h4(class: :@card_title) do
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
