# frozen_string_literal: true

module Views
  class Projects::Show < Application
    controller_variable :organisation, :project
    controller_variable :cards, :active_tab, :tab_counts

    def view_template
      main do
        h1 { @project.name }

        section do
          render Components::Card::Tabs.new(@cards, active: @active_tab, counts: @tab_counts)
        end
      end
    end
  end
end
