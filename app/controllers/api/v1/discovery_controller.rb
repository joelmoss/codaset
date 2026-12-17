# frozen_string_literal: true

class Api::V1::DiscoveryController < Api::V1::BaseController
  def context
    user = person(Current.user).merge(email: Current.user.email_address)
    render json: { user:, client: Current.api_client,
                   scopes: PrivateAccess.current.api_scopes,
                   environment: Rails.env, disposable: true, dataset_id: dataset.id,
                   imported_at: dataset.imported_at, categories: Status.categories.keys }
  end

  def organisations
    render_page(Current.user.organisations.preload(:default_workflow)) do |org|
      { id: org.id, name: org.name, personal: org.personal?,
        default_workflow_id: org.default_workflow.id }
    end
  end

  def members
    organisation = Current.user.organisations.find(params[:organisation_id])
    render_page(organisation.members) { person(it) }
  end

  def projects
    projects = Project.where(organisation: visible_organisations).preload(:project_workflows)
    render_page(projects) do |project|
      project.slice(:id, :name, :organisation_id, :default_workflow_id)
             .merge(workflow_ids: project.project_workflows.map(&:workflow_id).sort)
    end
  end

  def workflows
    render_page(Workflow.active.where(organisation: visible_organisations)) do |workflow|
      workflow.slice(:id, :name, :organisation_id)
    end
  end

  def workflow
    workflow = Workflow.active.where(organisation: Current.user.organisations).find(params[:id])
    data = workflow.slice(:id, :name, :organisation_id, :movement).merge(
      statuses: workflow_statuses(workflow),
      outcomes: workflow.outcomes.active.in_order.map { it.slice(:id, :name, :success) },
      roles: my_roles(workflow)
    )
    render json: { dataset_id: dataset.id, data: }
  end

  private

    def workflow_statuses(workflow)
      statuses = workflow.statuses.active.in_board_order.preload(:stage, :roles).to_a
      ids = statuses.map(&:id)
      moves = workflow.allowed_moves.group_by(&:from_status_id) if workflow.restricted?
      statuses.map do |status|
        destinations = ids & moves.fetch(status.id, []).map(&:to_status_id) if moves
        roles = status.roles.reject(&:archived_at).sort_by(&:name)
        status.slice(:id, :name, :category, :final, :closes_with_outcome_id, :requires_assignee,
                     :card_limit, :card_limit_blocks).merge(
                       label: status.label, allowed_destination_ids: destinations,
                       entry_roles: roles.map { it.slice(:id, :name) }
                     )
      end
    end

    def visible_organisations
      return Current.user.organisations if !params.key?(:organisation_id)

      Current.user.organisations.find(params[:organisation_id].to_s)
    end

    def my_roles(workflow)
      memberships = Current.user.organisation_memberships.where(organisation: workflow.organisation)
      workflow.roles.active.in_order.joins(:role_holders)
              .where(role_holders: { organisation_membership_id: memberships })
              .map { it.slice(:id, :name) }
    end
end
