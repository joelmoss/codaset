# frozen_string_literal: true

# Every change to which workflows a project uses (ADR 0004). Each one, in its transaction:
#
# - refuses an actor outside the project's organisation, and one inside it who may not change
#   its workflows (Project#manages_workflows?): an admin of either, or every member once the
#   organisation opens it to them. A nil actor is Codaset itself, as in Workflows::Command;
# - locks the workflows it names (`shared_workflows`), shared, then the project, so two people
#   changing its workflows take turns and none of the workflows can be archived meanwhile — the
#   one lock order (LockOrder, ADR 0005). FOR NO KEY UPDATE on the project, which does not block
#   a project_workflows insert's KEY SHARE on it;
# - signals the project's stream and its organisation's board stream, because the boards, the
#   switcher and the project's page all render from the project's workflows — and a ProjectWorkflow
#   row is not Syncable, so writing one signals nothing by itself.
module Projects
  class Command < ApplicationCommand
    prop :project, ::Project
    prop :actor, _Nilable(::User)

    private

      def run
        refuse!(:not_visible) if @actor&.organisation_ids&.exclude?(@project.organisation_id)
        refuse!(:not_project_workflow_manager) if @actor && !@project.manages_workflows?(@actor)

        lock_in_order!(shared: shared_workflows, projects: [@project])
        value = perform
        Sync::Buffer.add(@project, operation: :update)
        @project.workflows.each { Sync::Buffer.add(it, operation: :update) }
        value
      end

      # The workflows the command names, read before the locks: `find_workflow` re-reads them
      # under them.
      def shared_workflows = []

      def named_workflows(*ids)
        Workflow.where(id: ids.compact_blank, organisation_id: @project.organisation_id).to_a
      end

      # A live workflow of the project's organisation.
      def find_workflow(id)
        Workflow.active.find_by(id:, organisation_id: @project.organisation_id) ||
          refuse!(:workflow_missing)
      end

      def used?(workflow) = @project.project_workflows.exists?(workflow:)
  end
end
