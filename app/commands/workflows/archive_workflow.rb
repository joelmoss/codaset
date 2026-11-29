# frozen_string_literal: true

module Workflows
  # Archives a workflow after moving every card on it to a replacement (ADR 0004) — each to
  # Workflow#status_matching, the same as the preview `plan` shows. Every project using it uses the
  # replacement instead (as its default, if this was), and so does the organisation for cards with
  # no project. Archived, never destroyed: history keeps the names of the statuses cards left.
  #
  # Every lock is taken up front, in the one order (LockOrder, ADR 0005): this workflow and the
  # replacement, so two archives naming each other as replacement take turns and the second finds
  # the first archived; every project using it, which are handed over at the end; then every
  # status of both workflows and the cards in id order (Workflow::Switch#apply!). Whether it is the
  # last workflow and whether the replacement is live are read under those locks.
  class ArchiveWorkflow < Command
    prop :replacement_id, _Nilable(String), default: nil

    # A linked copy is the organisation's own to stop using.
    def self.allowed_on_linked_copy? = true
    def self.changes_definition? = false

    def self.plan(workflow:, replacement:)
      Workflow::Switch.new(cards: cards(workflow), from: workflow, to: replacement)
    end

    def self.cards(workflow)
      status_ids = workflow.statuses.select(Arel.sql('statuses.id::text'))
      Card.where(id: Transition.most_recent.where(stateable_type: 'Card', to_state: status_ids)
                               .select(:stateable_id))
    end

    def perform
      refuse!(:workflow_missing) if @workflow.archived_at
      if Workflow.active.where(organisation_id: @workflow.organisation_id)
                 .where.not(id: @workflow.id).none?
        refuse!(:last_workflow)
      end

      replacement = find_replacement
      projects = Project.joins(:project_workflows)
                        .where(project_workflows: { workflow_id: @workflow.id }).to_a
      lock_in_order!(projects:)
      count = self.class.plan(workflow: @workflow, replacement:)
                  .apply!(actor: @actor, source: 'workflow_archived')
      record(replacement: replacement.name, count:)

      hand_over_projects(projects, replacement)
      if @workflow.organisation_default?
        @workflow.update!(organisation_default: false)
        replacement.update!(organisation_default: true)
      end
      @workflow.update!(archived_at: Time.current)
      @workflow
    end

    private

      def locked_workflows
        [@replacement_id.presence &&
          Workflow.find_by(id: @replacement_id, organisation_id: @workflow.organisation_id)]
      end

      def find_replacement
        refuse!(:replacement_needed) if @replacement_id.blank?
        refuse!(:replacement_invalid) if @replacement_id == @workflow.id

        Workflow.active.find_by(id: @replacement_id, organisation_id: @workflow.organisation_id) ||
          refuse!(:workflow_missing)
      end

      # The projects locked up front. None can have started using this workflow since: adding one
      # to a project shares its lock (Projects::Command).
      def hand_over_projects(projects, replacement)
        projects.each do |project|
          project.project_workflows.find_or_create_by!(workflow: replacement)
          if project.default_workflow_id == @workflow.id
            project.update!(default_workflow: replacement)
          end
          project.project_workflows.where(workflow: @workflow).delete_all # rubocop:disable Codaset/BulkCardWrite -- join rows, project locked; signalled below
          Sync::Buffer.add(project, operation: :update)
        end
      end
  end
end
