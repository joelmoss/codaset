# frozen_string_literal: true

# Which workflows a project uses (ADR 0004), each change a command run as the signed-in user
# (ADR 0003): Projects::AddWorkflow, SetDefaultWorkflow and RemoveWorkflow. Removing one shows
# where its cards land first (`removal`), and posts the replacement that preview was drawn for.
# Every answer goes back to the project's settings, with a notice or the refusal.
class ProjectWorkflowsController < ApplicationController
  before_action :set_project
  before_action :refuse_unless_manager, only: :removal

  def create
    result = Projects::AddWorkflow.call(project: @project, actor: Current.user,
                                        workflow_id: params[:workflow_id].to_s)
    respond_to_command(result) { t('flash.projects.workflow_added', workflow: it.name) }
  end

  def default
    result = Projects::SetDefaultWorkflow.call(project: @project, actor: Current.user,
                                               workflow_id: params[:id].to_s)
    respond_to_command(result) { t('flash.projects.workflow_default', workflow: it.name) }
  end

  # The preview: where each of the project's cards on the workflow lands on the replacement
  # picked, the project's default by default — or, when that is the one going, its first other.
  def removal
    @workflow = @project.workflows.find(params[:id])
    @replacements = Workflow.active.where(organisation_id: @project.organisation_id)
                            .where.not(id: @workflow.id).order(:name).to_a
    @replacement = @replacements.find { it.id == params[:replacement_id] } ||
                   @replacements.find { it.id == @project.default_workflow_id } ||
                   @replacements.find { @project.uses?(it) } || @replacements.first
    return if @replacement.nil?

    @plan = Projects::RemoveWorkflow.plan(project: @project, workflow: @workflow,
                                          replacement: @replacement)
  end

  def destroy
    result = Projects::RemoveWorkflow.call(project: @project, actor: Current.user,
                                           workflow_id: params[:id].to_s,
                                           replacement_id: params[:replacement_id].presence)
    respond_to_command(result) { t('flash.projects.workflow_removed', workflow: it.name) }
  end

  private

    def set_project
      @organisation = Current.user.organisations.find(params[:organisation_id])
      @project = @organisation.projects.find(params[:project_id])
    end

    # The preview is of a change only someone who manages the organisation's workflows can make,
    # so anyone else goes back to the project's settings with the reason the command would give.
    def refuse_unless_manager
      return if @organisation.manages_workflows?(Current.user)

      redirect_to settings_path,
                  alert: t('commands.refused.not_project_workflow_manager')
    end

    # The workflows section, or the first for someone who may not manage them, who has none.
    def settings_path
      if @organisation.manages_workflows?(Current.user)
        settings_organisation_project_path(@organisation, @project, 'workflows')
      else
        edit_organisation_project_path(@organisation, @project)
      end
    end

    def respond_to_command(result, &)
      redirect_after_command(result, to: settings_path, &)
    end
end
