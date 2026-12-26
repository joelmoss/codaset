# frozen_string_literal: true

module Components
  # The organisation and project pages share these three tabs and their card table. Each tab
  # hides columns that would repeat the same value for every card.
  class Card::Tabs < Application
    include Phlexible::Rails::ControllerVariables

    controller_variable :organisation
    controller_variable project: { allow_undefined: true }

    TABS = [
      { id: 'triage',   label: 'Triage',         empty: 'No cards are in triage.' },
      { id: 'assigned', label: 'Assigned to me', empty: 'No cards are assigned to you yet.' },
      { id: 'created',  label: 'Created by me',  empty: "You haven't created any cards yet." }
    ].freeze

    prop :cards,  Enumerable, :positional
    prop :active, String
    prop :counts, Hash, default: -> { {} }

    def view_template
      nav(class: :@base, data: { card_views: true }, aria: { label: 'Card views' }) do
        TABS.each { |tab| render_tab(tab[:id], tab[:label]) }
      end

      render Components::Card::List.new(@cards,
                                        empty_label:,
                                        show_state: @active != 'triage',
                                        show_assignee: @active != 'assigned',
                                        show_creator: @active != 'created')
    end

    private

      def render_tab(id, label)
        active = id == @active
        a(
          href: tab_path(id),
          class: active ? %i[@tab @tab_active] : :@tab,
          aria: { current: active ? 'page' : nil }
        ) do
          plain label
          count = @counts[id]
          span(class: :@count) { count } if count
        end
      end

      def tab_path(tab)
        return view_context.organisation_path(@organisation, tab:) if !@project

        view_context.organisation_project_path(@organisation, @project, tab:)
      end

      def empty_label
        TABS.find { it[:id] == @active }&.fetch(:empty) || 'No cards here yet.'
      end
  end
end
