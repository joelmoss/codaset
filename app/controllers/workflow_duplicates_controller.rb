# frozen_string_literal: true

# Duplicate, from the workflows list: an independent copy of a workflow you can see, in its own
# organisation (Workflows::DuplicateWorkflow, which judges who may), opened in the editor.
class WorkflowDuplicatesController < ApplicationController
  def create
    workflow = Workflow.active.where(organisation_id: Current.user.organisation_ids)
                       .find(params[:workflow_id])
    result = Workflows::DuplicateWorkflow.call(workflow:, actor: Current.user)
    if result.refused?
      redirect_to workflows_path, alert: result.message, status: :see_other
    else
      redirect_to workflow_path(result.value), status: :see_other,
                                               notice: t('flash.workflows.duplicated',
                                                         workflow: workflow.name)
    end
  end
end
