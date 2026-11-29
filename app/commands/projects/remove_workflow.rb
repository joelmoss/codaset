# frozen_string_literal: true

module Projects
  # Stops a project using a workflow, after moving the project's cards on it to a replacement
  # (ADR 0004), each to Workflow#status_matching — the preview is `plan`, so what the person saw
  # is what happens.
  #
  # The replacement is any live workflow of the organisation: one the project already uses, or one
  # it starts using now, which is how a project switches its only workflow to another. Removing
  # the default makes the replacement the default. A replacement is needed whenever cards would
  # otherwise be left behind, or the project would be left with none.
  class RemoveWorkflow < Command
    prop :workflow_id, String
    prop :replacement_id, _Nilable(String), default: nil

    # The preview: where each of the project's cards on `workflow` lands on `replacement`.
    def self.plan(project:, workflow:, replacement:)
      Workflow::Switch.new(cards: cards(project, workflow), from: workflow, to: replacement)
    end

    def self.cards(project, workflow)
      status_ids = workflow.statuses.select(Arel.sql('statuses.id::text'))
      project.cards.where(id: Transition.most_recent.where(stateable_type: 'Card',
                                                           to_state: status_ids)
                                        .select(:stateable_id))
    end

    def perform
      workflow = @project.workflows.find_by(id: @workflow_id) || refuse!(:workflow_missing)
      replacement = replacement_for(workflow)

      if replacement
        @project.project_workflows.create!(workflow: replacement) if !used?(replacement)
        self.class.plan(project: @project, workflow:, replacement:)
            .apply!(actor: @actor, source: 'workflow_removed')
      end

      @project.update!(default_workflow: replacement) if @project.default_workflow_id == workflow.id
      @project.project_workflows.where(workflow:).delete_all # rubocop:disable Codaset/BulkCardWrite -- join rows, under the project lock; Projects::Command signals
      workflow
    end

    private

      def shared_workflows = named_workflows(@workflow_id, @replacement_id)

      def replacement_for(workflow)
        if @replacement_id.blank?
          needed = @project.default_workflow_id == workflow.id ||
                   self.class.cards(@project, workflow).exists?
          refuse!(:replacement_needed) if needed
          return
        end

        replacement = find_workflow(@replacement_id)
        refuse!(:replacement_invalid) if replacement == workflow
        replacement
      end
  end
end
