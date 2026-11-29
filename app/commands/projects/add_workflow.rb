# frozen_string_literal: true

module Projects
  # Starts using another of the organisation's workflows in a project. Moves nothing: its cards
  # stay where they are, and new cards can now be started on it.
  class AddWorkflow < Command
    prop :workflow_id, String

    def perform
      workflow = find_workflow(@workflow_id)
      refuse!(:workflow_in_use, workflow: workflow.name) if used?(workflow)

      @project.project_workflows.create!(workflow:)
      workflow
    end

    private

      def shared_workflows = named_workflows(@workflow_id)
  end
end
