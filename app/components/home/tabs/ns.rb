# frozen_string_literal: true

module Components
  class Home::Tabs < Application
    include Phlex::Rails::Helpers::Routes

    TABS = [
      { id: 'triage',   label: 'Triage' },
      { id: 'assigned', label: 'Assigned to me' },
      { id: 'created',  label: 'Created by me' }
    ].freeze

    prop :active, String

    def view_template
      nav class: :@base, role: 'tablist' do
        TABS.each { |tab| render_tab(tab) }
      end
    end

    private

      def render_tab(tab)
        active = tab[:id] == @active
        a(
          href: root_path(tab: tab[:id]),
          class: active ? %i[@tab @tab_active] : :@tab,
          role: 'tab',
          aria: { selected: active.to_s }
        ) { tab[:label] }
      end
  end
end
