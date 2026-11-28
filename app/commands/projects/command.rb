# frozen_string_literal: true

# Every change to which workflows a project uses (ADR 0004). Each one, in its transaction:
#
# - refuses an actor outside the project's organisation, and one inside it who does not manage its
#   workflows (Organisation#manages_workflows?): an admin, or every member once the organisation
#   opens it to them. A nil actor is Codaset itself, as in Workflows::Command;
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
        refuse!(:not_project_workflow_manager) if !manageable?

        @project.lock!
        value = perform
        Sync::Buffer.add(@project, operation: :update)
        @project.workflows.each { Sync::Buffer.add(it, operation: :update) }
        value
      end

      def manageable? = @actor.nil? || @project.organisation.manages_workflows?(@actor)

      # A live workflow of the project's organisation.
      def find_workflow(id)
        Workflow.active.find_by(id:, organisation_id: @project.organisation_id) ||
          refuse!(:workflow_missing)
      end

      def used?(workflow) = @project.project_workflows.exists?(workflow:)
  end
end
