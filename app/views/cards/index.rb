# frozen_string_literal: true

module Views
  class Cards::Index < Application
    controller_variable :phase, :kanban_columns

    def view_template
      # A refetch asks for the live region alone: no chrome, no nav, no layout (the controller
      # swaps in Views::Layouts::Bare). Same method renders it either way, so what the client
      # morphs in is by construction what a full page load would have shown.
      return render_board if controller.sync_fragment?

      main do
        h1 { "Kanban — #{@phase}" }

        nav do
          CardsController::PHASES.each do |p|
            current = p == @phase ? 'page' : nil
            a(href: cards_path(phase: p), aria: { current: current }) { p }
          end
        end

        render_board
      end
    end

    private

      def render_board
        render Components::Sync::Stream.new(
          subscription: { channel: 'Sync::BoardChannel' },
          heads: controller.sync_heads
        ) do
          render Components::Kanban::Board.new(phase: @phase, columns: @kanban_columns)
        end
      end
  end
end
