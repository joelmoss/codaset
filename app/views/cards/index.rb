# frozen_string_literal: true

module Views
  class Cards::Index < Application
    controller_variable :phase, :kanban_columns

    def view_template
      main do
        h1 { "Kanban — #{@phase}" }

        nav do
          CardsController::PHASES.each do |p|
            current = p == @phase ? 'page' : nil
            a(href: cards_path(phase: p), aria: { current: current }) { p }
          end
        end

        render Components::Kanban::Board::Component.new(
          phase: @phase,
          columns: @kanban_columns
        )
      end
    end
  end
end
