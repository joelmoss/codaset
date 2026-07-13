# frozen_string_literal: true

module Views
  class Home::Show < Application
    controller_variable :cards, :active_tab, :tab_counts

    def view_template
      main do
        render Components::Card::Tabs.new(@cards, active: @active_tab, counts: @tab_counts)
      end
    end
  end
end
