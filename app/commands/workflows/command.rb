# frozen_string_literal: true

# Every edit to a workflow (ADR 0004). Each one, in the transaction its change commits in:
#
# - refuses an actor who does not manage the workflow's organisation — an admin, or any member
#   once the organisation opens it to them (Organisation#manages_workflows?). A nil actor is
#   Codaset itself, which history already shows as "Codaset"; no request can make one, because
#   every controller runs a command as the signed-in user;
# - locks the workflow row, so two people editing at once take turns rather than interleaving
#   reorders;
# - records a WorkflowEvent naming the actor, the command and its `details`, so "every change to a
#   workflow is recorded, with who and when" holds by construction rather than by each command
#   remembering to;
# - signals the organisation's board and organisation streams, so every board, card page and
#   editor showing the workflow refetches its own render (docs/realtime-sync-plan.md).
#
# A subclass names its parameters as props, implements `perform`, and calls `record(**details)`
# with what its history entry reads with (see config/locales/en.yml `workflow_events`).
module Workflows
  class Command < ApplicationCommand
    prop :workflow, ::Workflow
    prop :actor, _Nilable(::User)

    def self.action = name.demodulize.underscore

    private

      def run
        @details = {}
        refuse!(:not_workflow_manager) if !manageable?
        @workflow.lock!
        value = perform
        @workflow.events.create!(actor: @actor, action: self.class.action, details: @details)
        Sync::Buffer.add(@workflow, operation: :update)
        value
      end

      def manageable? = @actor.nil? || @workflow.organisation.manages_workflows?(@actor)

      def record(**details) = @details.merge!(details)

      def find_status(id)
        @workflow.statuses.active.find_by(id:) || refuse!(:status_missing)
      end

      def find_stage(id) = @workflow.stages.find_by(id:) || refuse!(:stage_missing)

      def find_outcome(id)
        @workflow.outcomes.active.find_by(id:) || refuse!(:outcome_missing)
      end

      def find_role(id) = @workflow.roles.active.find_by(id:) || refuse!(:role_missing)

      # Saves, or refuses with the record's first error as the reason's text.
      def save!(record)
        return record if record.save

        refuse!(:invalid, message: record.errors.full_messages.to_sentence)
      end
  end
end
