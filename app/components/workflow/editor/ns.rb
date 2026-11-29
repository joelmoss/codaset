# frozen_string_literal: true

module Components
  # The workflow editor's body: the linked-copy banner, the head, the flow diagram, then statuses,
  # movement, roles, stages, outcomes, what the categories do and the workflow's history — each
  # its own part under this namespace (Workflow::Editor::Part). Every control is a small form
  # posting one command to WorkflowEditsController, so it works as plain HTML; the page's
  # <workflow-editor> submits them in the background and morphs the page instead.
  class Workflow::Editor < Application
    prop :workflow, ::Workflow
    prop :statuses, _Array(::Status)
    prop :outcomes, _Array(::Outcome)
    prop :roles, _Array(::Role)
    prop :projects, _Array(::Project)
    prop :events, _Array(::WorkflowEvent)
    prop :members, _Array(::User)
    prop :card_counts, Hash
    prop :open_counts, Hash
    prop :outcome_counts, Hash
    # `{ from_id => [to_id, ...] }` under restricted movement; nil under free.
    prop :allowed, _Nilable(Hash)
    # `{ status_id => [role_id, ...] }`: the roles each status lets move cards in.
    prop :admitted, Hash
    # `{ role_id => [user_id, ...] }`: who holds each role.
    prop :holders, Hash
    prop :manageable, _Boolean

    def view_template
      div(id: "workflow-#{@workflow.id}", class: :@editor) do
        render_read_only_notice if !@manageable
        render Link.new(workflow: @workflow, manageable: @manageable) if @workflow.linked?
        editable do
          render Head.new(workflow: @workflow, projects: @projects)
          render Flow.new(workflow: @workflow, statuses: @statuses, allowed: @allowed,
                          open_counts: @open_counts)
          render Statuses.new(workflow: @workflow, statuses: @statuses, outcomes: @outcomes,
                              roles: @roles, card_counts: @card_counts, admitted: @admitted)
          render Movement.new(workflow: @workflow, statuses: @statuses, allowed: @allowed)
          render Roles.new(workflow: @workflow, roles: @roles, members: @members,
                           admitted: @admitted, holders: @holders, manageable: @manageable)
          render Stages.new(workflow: @workflow, statuses: @statuses) if @workflow.stages.any?
          render Outcomes.new(workflow: @workflow, outcomes: @outcomes,
                              outcome_counts: @outcome_counts)
          render Categories.new(workflow: @workflow)
          render History.new(workflow: @workflow, events: @events)
        end
      end
    end

    private

      # The one place the editor answers who may edit (ADR 0004): every control sits in this
      # fieldset, which disables them all for someone who doesn't manage the organisation's
      # workflows, and the stylesheet hides the controls that only add or remove. The commands
      # refuse them regardless; this only stops offering what would be refused.
      def editable(&)
        fieldset(class: :@editable, disabled: !@manageable,
                 data: { editable: true, linked: @workflow.linked? || nil }, &)
      end

      def render_read_only_notice
        p(class: :@read_only, data: { read_only: true }) { I18n.t('workflows.read_only') }
      end
  end
end
