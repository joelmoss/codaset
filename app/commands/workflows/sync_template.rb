# frozen_string_literal: true

module Workflows
  # Brings one of Codaset's template workflows level with its definition in Workflow::Template, as
  # one new version that every linked copy of it is then offered (ADR 0004). Run by Codaset itself
  # (a nil actor) through `Workflow::Template.sync!` from `.hatchbox/post-deploy`.
  #
  # Refuses with `:unchanged` when the workflow already is what the definition builds, so a deploy
  # that changed no definition records nothing and offers nothing.
  #
  # Each part is matched to the definition by name — a status by "Stage/Name", as the definitions
  # name it — and updated in place, because a linked copy finds its parts again by the ids they
  # were copied from (Workflow::Update). What the definition no longer has is removed as the editor
  # removes it: statuses, outcomes and roles archived, stages destroyed.
  class SyncTemplate < Command
    prop :template, ::Workflow::Template

    # A deploy can overlap a dataset reset. This locks the workflow row and then reads its
    # statuses, while TRUNCATE locks statuses before workflows: wait out the replacement before
    # taking any lock, and hold the replacement's drain off until this commits.
    def call = Dogfood::Maintenance.with_access(wait: true) { super }

    def perform
      definition = @template.definition
      # Compared under the workflow's lock, which Workflows::Command#run takes (and reloads) before
      # `perform`, so two deploys syncing at once apply a definition once.
      refuse!(:unchanged) if ::Workflow::Template.definition_of(@workflow) == definition

      record(template: @template.name)
      # Every status, before any card is read (LockOrder, ADR 0005): no card moves into one this
      # removes meanwhile.
      lock_in_order!(statuses: @workflow.statuses.to_a)
      stages = sync_stages
      outcomes = sync_outcomes
      roles = sync_roles
      statuses = sync_statuses(stages, outcomes, roles)
      remove_statuses(statuses)
      remove_rest(stages, outcomes, roles)
      sync_moves(statuses)
      @workflow.update!(name: @template.name, movement: definition[:movement])
    end

    private

      def sync_stages
        existing = @workflow.stages.index_by(&:name)
        @template.stages.each_with_index.to_h do |name, index|
          stage = existing[name] || @workflow.stages.build(name:)
          stage.update!(position: index + 1)
          [name, stage]
        end
      end

      def sync_outcomes
        existing = @workflow.outcomes.active.index_by(&:name)
        @template.outcomes.each_with_index.to_h do |(name, success), index|
          outcome = existing[name] || @workflow.outcomes.build(name:)
          outcome.update!(success:, position: index + 1)
          [name, outcome]
        end
      end

      def sync_roles
        existing = @workflow.roles.active.index_by(&:name)
        @template.role_names.each_with_index.to_h do |name, index|
          role = existing[name] || @workflow.roles.build(name:)
          role.update!(position: index + 1)
          [name, role]
        end
      end

      # `{ ref => status }`, every status the definition names, in its order.
      def sync_statuses(stages, outcomes, roles)
        existing = @workflow.statuses.active.includes(:stage)
                            .index_by { ::Workflow::Template.ref(it.stage&.name, it.name) }
        final = @template.final_index
        @template.statuses.each_with_index.to_h do |definition, index|
          ref = @template.ref_of(definition)
          status = existing[ref] || @workflow.statuses.build(name: definition.fetch(:name))
          status.update!(
            category: definition.fetch(:category), colour: @template.colour_of(definition),
            position: index + 1, final: index == final, stage: stages[definition[:stage]],
            card_limit: definition[:limit], card_limit_blocks: false,
            requires_assignee: definition[:assignee] || false,
            closes_with_outcome: definition[:closes] && outcomes.fetch(definition[:closes]),
            roles: (definition[:roles] || []).map { roles.fetch(it) }
          )
          [ref, status]
        end
      end

      # A status the definition dropped: its cards go where the workflow's own fallback puts them,
      # as when a person deletes one, and it is archived. The cards of every status dropped are
      # walked once, in id order (LockOrder, ADR 0005), each sent on from the status it is in.
      def remove_statuses(statuses)
        live = statuses.values
        removed = @workflow.statuses.active.where.not(id: live.map(&:id)).to_a
        targets = removed.to_h { [it.id, @workflow.status_matching(it, live:)] }
        LockOrder.each_card(Card.at_any_status(removed), at: removed) do |card|
          card.record_transition!(targets.fetch(card.current_state).id,
                                  metadata: { actor_id: nil, source: 'status_deleted' })
        end
        removed.each do |status|
          status.update!(archived_at: Time.current, final: false, closes_with_outcome: nil)
        end
      end

      def remove_rest(stages, outcomes, roles)
        @workflow.stages.where.not(id: stages.values.map(&:id)).destroy_all
        @workflow.outcomes.active.where.not(id: outcomes.values.map(&:id))
                 .update_all(archived_at: Time.current) # rubocop:disable Rails/SkipsModelValidations, Codaset/BulkCardWrite -- workflow locked; signalled
        @workflow.roles.active.where.not(id: roles.values.map(&:id))
                 .update_all(archived_at: Time.current) # rubocop:disable Rails/SkipsModelValidations, Codaset/BulkCardWrite -- workflow locked; signalled
      end

      def sync_moves(statuses)
        @workflow.allowed_moves.delete_all # rubocop:disable Codaset/BulkCardWrite -- rule rows, workflow locked; signalled
        @template.edges&.each do |from, tos|
          tos.each do |to|
            @workflow.allowed_moves.create!(from_status: statuses.fetch(from),
                                            to_status: statuses.fetch(to))
          end
        end
      end
  end
end
