# frozen_string_literal: true

module Components
  # The tabbed card view shared by the home dashboard and the organisation/project show pages: a
  # tab strip (triage / assigned / created) above the active tab's card table. It is the single
  # source of truth for the tab labels, each tab's empty-state copy, and which columns the table
  # hides for the active tab (e.g. the State column is noise on the all-triage tab). Tab links
  # point back at the current page, preserving its org/project context via the controller
  # variables, so the same component drives all three pages unchanged.
  class Card::Tabs < Application
    include Phlexible::Rails::ControllerVariables

    controller_variable organisation: { allow_undefined: true },
                        project: { allow_undefined: true }

    TABS = [
      { id: 'triage',   label: 'Triage',         empty: 'No cards are in triage.' },
      { id: 'assigned', label: 'Assigned to me', empty: 'No cards are assigned to you yet.' },
      { id: 'created',  label: 'Created by me',  empty: "You haven't created any cards yet." }
    ].freeze

    prop :cards,  Enumerable, :positional
    prop :active, String
    prop :counts, Hash, default: -> { {} }
    prop :dashboard, Hash, default: -> { {} }

    def view_template
      nav(class: :@base, data: { card_views: true }, aria: { label: 'Card views' }) do
        if @dashboard.empty?
          TABS.each { |tab| render_tab(tab[:id], tab[:label]) }
        else
          ::Card::DashboardQuery::VIEWS.each { |id, label| render_tab(id, label) }
        end
      end
      return yield if block_given?

      render Components::Card::List.new(@cards,
                                        empty_label:,
                                        show_state: @active != 'triage',
                                        show_assignee: @active != 'assigned',
                                        show_creator: @active != 'created')
    end

    private

      def render_tab(id, label)
        active = id == @active && !@dashboard[:q]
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

      # Each tab links back to the current page, preserving its org/project context and only
      # swapping the tab query param. The home dashboard has neither, so it falls through to root.
      def tab_path(tab)
        if @project
          view_context.organisation_project_path(@organisation, @project, tab:)
        elsif @organisation
          view_context.organisation_path(@organisation, tab:)
        else
          view_context.root_path(@dashboard.except(:q).merge(tab:))
        end
      end

      def empty_label
        TABS.find { it[:id] == @active }&.fetch(:empty) || 'No cards here yet.'
      end
  end
end
