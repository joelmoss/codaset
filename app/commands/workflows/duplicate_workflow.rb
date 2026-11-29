# frozen_string_literal: true

module Workflows
  # An independent copy of a workflow, in the same organisation (ADR 0004): its statuses, stages,
  # outcomes, roles, entry rules and allowed moves, but not who holds the roles, nor its history.
  # Unlike a linked copy it records no source, so nothing is offered to it and it can be edited
  # freely — which makes duplicating a linked copy a way to adapt it without detaching it.
  #
  # It stays in the workflow's own organisation, so a private workflow never leaves it: a copy in
  # another organisation is a linked copy, which sharing governs. Only someone who manages that
  # organisation's workflows may duplicate one.
  class DuplicateWorkflow < ApplicationCommand
    include CopiesParts

    prop :workflow, ::Workflow
    prop :actor, ::User

    private

      def perform
        organisation = @workflow.organisation
        refuse!(:not_workflow_manager) if !organisation.manages_workflows?(@actor)
        # Shared before any of its parts are read, and held until they are copied (ADR 0005), so an
        # edit or an accepted update landing meanwhile cannot leave the copy half of each.
        lock_in_order!(shared: [@workflow])
        refuse!(:workflow_missing) if @workflow.archived_at

        copy = ::Workflow.create!(
          organisation:, movement: @workflow.movement,
          name: I18n.t('workflows.duplicate_name', name: @workflow.name)
        )
        copy_parts(@workflow, copy)
        copy.events.create!(actor: @actor, action: 'duplicate_workflow', version: copy.version,
                            details: { source: @workflow.name })
        Sync::Buffer.add(copy, operation: :create)
        copy
      end
  end
end
