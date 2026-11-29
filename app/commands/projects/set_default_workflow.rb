# frozen_string_literal: true

module Projects
  # Makes another workflow the project already uses its default, which new cards start on. Moves
  # nothing — switching the project off its old default is Projects::RemoveWorkflow.
  class SetDefaultWorkflow < Command
    prop :workflow_id, String

    def perform
      workflow = find_workflow(@workflow_id)
      refuse!(:workflow_unused, workflow: workflow.name) if !used?(workflow)

      @project.update!(default_workflow: workflow)
      workflow
    end

    private

      def shared_workflows = named_workflows(@workflow_id)
  end
end
