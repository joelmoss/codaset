# frozen_string_literal: true

# The workflow editor (ADR 0004): a workflow's flow diagram, statuses, stages and outcomes, and its
# history. Edits go to WorkflowEditsController as commands; this only reads, but for New workflow.
# Every member of the organisation can see it; only those who manage its workflows get working
# controls.
#
# Synced like the board: the page listens to its organisation's board stream, which every workflow
# edit signals, so two people editing one workflow see each other's changes, and the editor's own
# script refetches this action's fragment after each edit rather than reloading.
class WorkflowsController < ApplicationController
  include ControllerConcerns::SyncFragment

  syncs :show

  HISTORY_LIMIT = 50

  def index
    @workflows = workflows.active.includes(:organisation, source: :organisation).order(:name)
    @creatable = Current.user.organisations.order(:personal, :name)
                        .select { it.manages_workflows?(Current.user) }
    @managed = @creatable.to_set(&:id)
  end

  def show
    @workflow = workflows.find(params[:id])
    @statuses = @workflow.statuses.active.in_board_order.includes(:stage, :closes_with_outcome).to_a
    @outcomes = @workflow.outcomes.active.in_order.to_a
    @card_counts = counts_by_status
    @open_counts = counts_by_status(closed_at: nil)
    @outcome_counts = Card.where(outcome: @outcomes).group(:outcome_id).count
    @projects = @workflow.projects.order(:name).to_a
    @events = @workflow.events.includes(:actor).limit(HISTORY_LIMIT).to_a
    @allowed = allowed_moves
    @roles = @workflow.roles.active.in_order.to_a
    @admitted = StatusRole.where(status: @statuses, role: @roles).pluck(:status_id, :role_id)
                          .group_by(&:first).transform_values { it.map(&:last) }
    @manageable = @workflow.organisation.manages_workflows?(Current.user)
    @members = @workflow.organisation.members.order(:email_address).to_a
    @holders = role_holders
  end

  # New workflow: a blank one in the organisation picked (Workflows::CreateWorkflow), opened in the
  # editor to shape.
  def create
    organisation = Current.user.organisations.find(params[:organisation_id])
    result = Workflows::CreateWorkflow.call(organisation:, actor: Current.user)
    if result.refused?
      redirect_to workflows_path, alert: result.message, status: :see_other
    else
      redirect_to workflow_path(result.value), status: :see_other,
                                               notice: t('flash.workflows.created',
                                                         workflow: result.value.name)
    end
  end

  private

    def workflows = Workflow.where(organisation_id: Current.user.organisation_ids)

    # `{ from_id => [to_id, ...] }` under restricted movement, as Workflow::FlowLayout and the grid
    # read it; nil under free movement. Empty, never nil, when a restricted workflow allows nothing,
    # so the diagram still flags every status cards cannot leave.
    def allowed_moves
      return if @workflow.free?

      @workflow.allowed_moves.pluck(:from_status_id, :to_status_id)
               .group_by(&:first).transform_values { it.map(&:last) }
    end

    # `{ role_id => [user_id, ...] }`: who holds each role in the workflow's organisation.
    def role_holders
      RoleHolder.where(role: @roles).joins(:organisation_membership)
                .pluck(:role_id, 'organisation_memberships.user_id')
                .group_by(&:first).transform_values { it.map(&:last) }
    end

    def counts_by_status(**conditions)
      Card.where(conditions).joins(:transitions)
          .merge(Transition.most_recent.where(to_state: @statuses.map(&:id)))
          .group('transitions.to_state').count
    end

    # Named before the workflow is loaded (the head-before-data rule). Every edit to the workflow
    # signals its organisation's board stream, which is one of the viewer's boards. All of them,
    # not only that one: every BoardChannel page shares one leader tab, and this page may lead for
    # an open dashboard. Joining an organisation signals only the viewer's personal board, so
    # without it this page would never see its head keys change and never resubscribe.
    def sync_stream_names
      return [] if !workflows.exists?(id: params[:id])

      Sync::Streams.for_user(Current.user)
    end
end
