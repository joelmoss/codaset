# frozen_string_literal: true

# Kanban board for one workflow: one column per status, in board order, grouped under their
# stages. Cards are draggable; the WebComponent (ns.js) handles drop → PATCH /cards/:id/move.
#
# A drag changes the status and order through the move command: a PATCH to `/cards/:id/move`
# carrying `status_id` (the destination) and a destination anchor. See Card::Move.
#
# ## Rendered moves
#
# The rules live only on the server (ADR 0003), so the board renders their answers: each open card
# carries `data-refused`, the statuses its viewer may not move it to, and the board carries
# `data-reasons`, the distinct sentences saying why. A card names a reason by its index, because
# a whole board's refusals mostly say the same few things and the page should not repeat them.
# Refusals, not permissions: they are the minority on most boards.
#
# Card limits are the one rule the client applies itself, because a limit depends on what is in
# the column at the moment of the drag rather than on the card. Each limited column carries its
# true total (a column truncated for display still counts everything), its limit, whether the limit
# blocks, and the sentence the server would answer with. The server checks again either way.
#
# Anything that changes these answers — a move, an assignee, a role — signals the board, and the
# viewer's refetched fragment brings fresh ones.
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
    register_element :kanban_board
    register_element :kanban_column

    prop :workflow, ::Workflow
    prop :columns, _Array(::CardsController::KanbanColumn)
    # The viewer's rules. Without them (a board rendered for nobody), nothing is refused.
    prop :rules, _Nilable(::Workflow::Rules)
    # A card limit counts one project's cards (ADR 0004), so the organisation-wide board, which
    # shows every project's, renders counts without limits — the server still judges each drop
    # against the card's own project. It names each card's project instead.
    prop :organisation_wide, _Boolean, default: false

    def view_template
      staged = @columns.any? { it.status.stage_id }
      @reasons = {}
      cards = @columns.flat_map { |column| column.cards.map { [it, refusals_for(it)] } }.to_h

      kanban_board(id: "kanban-#{@workflow.id}", class: :@base,
                   data: { workflow_id: @workflow.id, update_url: '/cards', staged:,
                           reasons: @reasons.keys.to_json }) do
        @refusals = cards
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

        kanban_column(id: "column-#{status.id}", class: :@column,
                      data: { state: status.id, **limit_data(column) },
                      'on-dragover': 'onDragOver', 'on-drop': 'onDrop') do
          header(class: :@column_header) do
            h3(class: :@column_title) do
              span(class: :@swatch, data: { colour: status.colour },
                   aria: { hidden: 'true' })
              plain status.name
            end
            over_limit = over_limit?(column) ? 'true' : nil
            span(id: "count-#{status.id}", class: :@count, data: { over_limit: }) do
              count_label_for(column)
            end
          end
          render_hidden_note(column) if column.hidden.positive?

          # `data-sync-scroll` because the column scrolls its own cards: a morph that rebuilds it
          # would otherwise drop whoever is reading it back to the top. It is the `id` alongside it
          # that lets the scroll be restored — see morph.js#captureScroll.
          div(id: "dropzone-#{status.id}", class: :@dropzone,
              data: { target: 'dropzone', sync_scroll: true }) do
            column.cards.each { |card| render_card(card) }
          end
        end
      end

      # A limit still counts the cards a viewer's filters leave out, so a column can be full with
      # few to see.
      def render_hidden_note(column)
        limited = column.status.card_limit && !@organisation_wide
        p(id: "hidden-#{column.status.id}", class: :@hidden_note) do
          I18n.t(limited ? 'hidden_in_limit' : 'hidden', scope: 'cards.filters',
                                                         count: column.hidden)
        end
      end

      def render_card(card)
        article(
          id: "card-#{card.id}",
          class: :@card,
          draggable: 'true',
          data: { card_id: card.id, card_state: card.current_state, refused: @refusals[card] },
          'on-dragstart': 'onDragStart',
          'on-dragend': 'onDragEnd'
        ) do
          div(class: :@card_head) do
            if card.type.present?
              span(class: :@card_type_icon, data: { type: card.type }, role: 'img',
                   aria: { label: "Type: #{card.type}" }, title: card.type)
            end
            render Components::Card::Number.new(card)
            render Components::Card::Person.new(user: card.assignee, compact: true)
          end
          h4(class: :@card_title) do
            a(href: view_context.card_path(card), class: :@card_link, draggable: 'false') do
              card.title
            end
          end
          render Components::Card::ParentLink.new(card)
          render Components::Card::BlockedBadge.new(card)
          p(class: :@card_project) { card.project&.name || 'No project' } if @organisation_wide
        end
      end

      # `{ status_id => reason index }` as JSON, or nil when nothing is refused, so an
      # unconstrained card carries no attribute at all.
      def refusals_for(card)
        return if @rules.nil?

        refused = @rules.refusals(card)
        return if refused.empty?

        refused.transform_values { @reasons[it.message] ||= @reasons.size }.to_json
      end

      def limit_data(column)
        status = column.status
        return { total: column.total } if status.card_limit.nil? || @organisation_wide

        args = { status: status.name, limit: status.card_limit }
        { total: column.total, card_limit: status.card_limit,
          limit_blocks: status.card_limit_blocks ? 'true' : nil,
          limit_reason: I18n.t('commands.refused.limit_reached', **args) }
      end

      def over_limit?(column)
        return false if @organisation_wide

        column.status.card_limit && column.total > column.status.card_limit
      end

      def count_label_for(column)
        if column.status.card_limit && !@organisation_wide
          return "#{column.total} / #{column.status.card_limit}"
        end

        shown = column.total - column.hidden
        shown > column.cards.size ? "#{column.cards.size} of #{shown}" : shown.to_s
      end
  end
end
