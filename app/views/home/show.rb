# frozen_string_literal: true

module Views
  class Home::Show < Application
    controller_variable :cards
    controller_variable :active_tab

    EMPTY_LABELS = {
      'assigned' => 'No cards are assigned to you yet.',
      'created' => "You haven't created any cards yet.",
      'triage' => 'No cards are in triage.'
    }.freeze

    def view_template
      main do
        render Components::Home::Tabs.new(active: @active_tab)
        render Components::Card::List.new(@cards,
                                          empty_label: EMPTY_LABELS[@active_tab],
                                          show_state: @active_tab != 'triage',
                                          show_assignee: @active_tab != 'assigned',
                                          show_creator: @active_tab != 'created')
      end
    end
  end
end
