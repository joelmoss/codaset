# frozen_string_literal: true

module Views
  class Home::Show < Application
    controller_variable :cards
    controller_variable :active_tab

    EMPTY_LABELS = {
      'assigned' => 'No cards are assigned to you yet.',
      'created' => "You haven't created any cards yet."
    }.freeze

    def view_template
      main do
        h1 { 'Your cards' }

        render Components::Home::Tabs::Component.new(active: @active_tab)
        render Components::Card::List::Component.new(@cards,
                                                     empty_label: EMPTY_LABELS[@active_tab])
      end
    end
  end
end
