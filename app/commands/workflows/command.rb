# frozen_string_literal: true

# Every edit to a workflow (ADR 0004). Each one, in the transaction its change commits in:
#
# - refuses an actor who does not manage the workflow's organisation — an admin, or any member
#   once the organisation opens it to them (Organisation#manages_workflows?). A nil actor is
#   Codaset itself, which history already shows as "Codaset"; no request can make one, because
#   every controller runs a command as the signed-in user;
# - refuses any edit to a linked copy but what is per organisation — who holds its roles, its
#   status colours, its sharing — and accepting an update or detaching (`allowed_on_linked_copy?`);
# - counts a new version of the workflow, unless the command changes only what is per
#   organisation (`changes_definition?`), so a linked copy can tell its source has moved on;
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

    # May this command change a linked copy (ADR 0004)? Only what is naturally per organisation.
    def self.allowed_on_linked_copy? = false

    # Does it change what a linked copy would be offered? Not when it only changes what is per
    # organisation.
    def self.changes_definition? = true

    private

      def run
        @details = {}
        refuse!(:not_workflow_manager) if !manageable?
        @workflow.lock!
        if @workflow.linked? && !self.class.allowed_on_linked_copy?
          refuse!(:linked_copy, source: @workflow.source&.name || @workflow.name)
        end
        value = perform
        @workflow.update!(version: @workflow.version + 1) if self.class.changes_definition?
        @workflow.events.create!(actor: @actor, action: self.class.action, details: @details,
                                 version: @workflow.version)
        signal
        value
      end

      # Every view of the workflow, and of each linked copy that may now be offered an update.
      def signal
        Sync::Buffer.add(@workflow, operation: :update)
        return if !self.class.changes_definition?

        @workflow.linked_copies.active.find_each { Sync::Buffer.add(it, operation: :update) }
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
