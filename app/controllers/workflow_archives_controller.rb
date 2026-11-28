# frozen_string_literal: true

# Archiving a workflow (ADR 0004): `new` previews where every card on it lands on the replacement
# picked, and `create` runs Workflows::ArchiveWorkflow with that replacement. Only someone who
# manages the organisation's workflows may: the command refuses anyone else, and `new` sends them
# back to the workflow rather than preview a change they cannot make.
class WorkflowArchivesController < ApplicationController
  before_action :set_workflow
  before_action :refuse_unless_manager, only: :new

  def new
    @replacements = Workflow.active.where(organisation_id: @workflow.organisation_id)
                            .where.not(id: @workflow.id).order(:name).to_a
    @replacement = @replacements.find { it.id == params[:replacement_id] } ||
                   @replacements.find(&:organisation_default?) || @replacements.first
    return if @replacement.nil?

    @plan = Workflows::ArchiveWorkflow.plan(workflow: @workflow, replacement: @replacement)
    @projects = @workflow.projects.order(:name).to_a
  end

  def create
    result = Workflows::ArchiveWorkflow.call(workflow: @workflow, actor: Current.user,
                                             replacement_id: params[:replacement_id].presence)
    if result.ok?
      flash[:notice] = t('flash.workflows.archived', workflow: @workflow.name)
      redirect_to workflows_path, status: :see_other
    else
      flash[:alert] = result.message
      redirect_to new_workflow_archive_path(@workflow, replacement_id: params[:replacement_id]),
                  status: :see_other
    end
  end

  private

    def refuse_unless_manager
      return if @workflow.organisation.manages_workflows?(Current.user)

      redirect_to workflow_path(@workflow), alert: t('commands.refused.not_workflow_manager')
    end

    def set_workflow
      @workflow = Workflow.active.where(organisation_id: Current.user.organisation_ids)
                          .find(params[:workflow_id])
    end
end
