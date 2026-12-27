# frozen_string_literal: true

module Views
  # The dashboard's workspace, narrowed to one organisation, under how its projects stand.
  class Organisations::Show < CardWorkspace
    controller_variable :organisation

    private

      def page_path(query = {}) = view_context.organisation_path(@organisation, query)
      def rail_label = @organisation.name
      def search_label = "Search #{@organisation.name}"
      def filter_names = %i[project_id blocked children]
      def organisation_shown? = false
      def new_card_path = view_context.new_card_path(organisation_id: @organisation.id)

      def render_place
        header(class: :@place) { h2 { @organisation.name } }
      end

      def render_rail_links
        open = @organisation.cards.unclosed.group(:project_id).count
        admin = @organisation.admin?(Current.user)
        h3 { 'Projects' } if admin || projects.any? || open.key?(nil)
        projects.each do |project|
          rail_link(view_context.organisation_project_path(@organisation, project), 'project',
                    project.name, count: open.fetch(project.id, 0))
        end
        if open.key?(nil)
          rail_link(path(project_id: 'none', tab: 'open', q: nil), 'open', 'No project',
                    count: open[nil])
        end
        if admin
          rail_link(view_context.new_organisation_project_path(@organisation), 'add', 'New project')
        end
        # A personal organisation cannot be renamed or deleted, so it has no settings.
        return if @organisation.personal?

        h3 { 'Manage' }
        rail_link(view_context.edit_organisation_path(@organisation), 'filter',
                  'Members and settings')
      end

      # Here even with no projects: the first may arrive live, which brings only markup, so the
      # panel's stylesheet and the script that closes it on a narrow screen must already have it.
      def render_summary
        summary_panel('Projects') do
          render_no_projects if projects.empty?
          render Components::CardSummary.new(
            records: projects, cards: @organisation.cards, by: :project_id, shown: 5,
            path: ->(project) { view_context.organisation_project_path(@organisation, project) },
            note: ->(project) { project.code }
          )
        end
      end

      def render_no_projects
        p(class: :@none) do
          plain 'No projects yet.'
          next if !@organisation.admin?(Current.user)

          whitespace
          a(href: view_context.new_organisation_project_path(@organisation)) do
            'Create the first one'
          end
        end
      end

      def projects = @projects ||= @organisation.projects.order(:name).to_a
  end
end
