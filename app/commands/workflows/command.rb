# frozen_string_literal: true

# Every edit to a workflow (ADR 0004). Each one, in the transaction its change commits in:
#
# - refuses an actor who does not manage the workflow's organisation — an admin, or any member
#   once the organisation opens it to them (Organisation#manages_workflows?). A nil actor is
#   Codaset itself, which history already shows as "Codaset"; no request can make one, because
#   every controller runs a command as the signed-in user;
# - refuses any edit to a linked copy but what is per organisation — who holds its roles, its
#   status colours — and accepting an update or detaching (`allowed_on_linked_copy?`);
# - counts a new version of the workflow, unless the command changes only what is per
#   organisation (`changes_definition?`), so a linked copy can tell its source has moved on. A
#   copy's own colours and role holders are never a version of it;
# - locks the workflow row, so two people editing at once take turns rather than interleaving
#   reorders, and a card move, which shares it, judges the rules as they are before or after the
#   edit, never halfway. A command that needs other workflows locked too names them
#   (`locked_workflows`, `shared_workflows`), so all of them are taken at once, in id order
#   (LockOrder, ADR 0005);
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

    # Which part of the workflow editor the command changes, which a plain form post returns to:
    # the id of a panel (`:statuses`, `:stages`, `:outcomes`, `:movement`, `:roles`), or `:status`
    # for the row of the status it names. Anything about the workflow as a whole is `:statuses`.
    def self.editor_section = :statuses

    # The instance's answer, for a command whose answer depends on the workflow it edits.
    delegate :changes_definition?, to: :class

    private

      def run
        @details = {}
        refuse!(:not_workflow_manager) if !manages_workflows?(@workflow.organisation)
        lock_in_order!(workflows: [@workflow, *locked_workflows], shared: shared_workflows)
        if @workflow.linked? && !self.class.allowed_on_linked_copy?
          refuse!(:linked_copy, source: @workflow.source&.name || @workflow.name)
        end
        value = perform
        # Only a change to the definition is a version, and only a version is what a linked copy
        # is shown as "what changed": never who holds a role, or anything else per organisation.
        version = (@workflow.version + 1 if changes_definition?)
        @workflow.update!(version:) if version
        @workflow.events.create!(actor: @actor, action: self.class.action, details: @details,
                                 version:)
        Sync::Buffer.add(@workflow, operation: :update)
        value
      end

      # Other workflows the command writes, locked with this one (FOR NO KEY UPDATE), and ones it
      # only reads and needs held still (FOR SHARE). Read before any lock is taken, so a command
      # re-reads them under the lock before relying on them.
      def locked_workflows = []
      def shared_workflows = []

      def record(**details) = @details.merge!(details)

      def find_status(id)
        @workflow.statuses.active.find_by(id:) || refuse!(:status_missing)
      end

      def find_stage(id) = @workflow.stages.find_by(id:) || refuse!(:stage_missing)

      def find_outcome(id)
        @workflow.outcomes.active.find_by(id:) || refuse!(:outcome_missing)
      end

      def find_role(id) = @workflow.roles.active.find_by(id:) || refuse!(:role_missing)

      # Renames the workflow or one of its parts, recording both names for its history entry.
      def rename!(part, name)
        record(from: part.name, to: name)
        part.name = name
        save!(part)
      end

      # Saves, or refuses with the record's first error as the reason's text.
      def save!(record)
        return record if record.save

        refuse!(:invalid, message: record.errors.full_messages.to_sentence)
      end
  end
end
