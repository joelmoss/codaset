# frozen_string_literal: true

module Views
  # The dashboard's workspace, narrowed to one project, under how its workflows stand.
  class Projects::Show < CardWorkspace
    controller_variable :organisation, :project

    private

      def page_path(query = {})
        view_context.organisation_project_path(@organisation, @project, query)
      end

      def rail_label = @project.name
      def search_label = "Search #{@project.name}"
      def filter_names = %i[blocked children]
      def location_shown? = false

      # A project has real boards, one per workflow, which this read-only layout is not.
      def board_label = 'By category'

      def new_card_path
        view_context.new_card_path(organisation_id: @organisation.id, project_id: @project.id)
      end

      def render_place
        header(class: :@place) do
          a(href: view_context.organisation_path(@organisation)) { "← #{@organisation.name}" }
          h2 { @project.name }
          small { @project.code }
        end
      end

      def render_rail_links
        open = @project.cards.unclosed.at_current_status.group('statuses.workflow_id').count
        h3 { 'Boards' }
        workflows.each do |workflow|
          rail_link(view_context.cards_path(project_id: @project.id, workflow_id: workflow.id),
                    'board', workflow.name, count: open.fetch(workflow.id, 0))
        end
        return if !@organisation.manages_workflows?(Current.user)

        h3 { 'Manage' }
        rail_link(view_context.edit_organisation_project_path(@organisation, @project), 'filter',
                  'Project settings')
      end

      def render_summary
        summary_panel('Workflows') do
          render Components::WorkflowsSummary.new(project: @project, workflows:)
        end
      end

      def workflows = @workflows ||= @project.workflows.active.order(:name).to_a
  end
end
