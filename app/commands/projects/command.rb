# frozen_string_literal: true

# Every change to which workflows a project uses (ADR 0004). Each one, in its transaction:
#
# - refuses an actor outside the project's organisation;
# - locks the project, so two people changing its workflows take turns;
# - signals the project's stream and its organisation's board stream, because the boards, the
#   switcher and the Overview all render from the project's workflows — and a ProjectWorkflow row
#   is not Syncable, so writing one signals nothing by itself.
module Projects
  class Command < ApplicationCommand
    prop :project, ::Project
    prop :actor, _Nilable(::User)

    private

      def run
        refuse!(:not_visible) if @actor&.organisation_ids&.exclude?(@project.organisation_id)

        @project.lock!
        value = perform
        Sync::Buffer.add(@project, operation: :update)
        @project.workflows.each { Sync::Buffer.add(it, operation: :update) }
        value
      end

      # A live workflow of the project's organisation.
      def find_workflow(id)
        Workflow.active.find_by(id:, organisation_id: @project.organisation_id) ||
          refuse!(:workflow_missing)
      end

      def used?(workflow) = @project.project_workflows.exists?(workflow:)
  end
end
