# frozen_string_literal: true

# An update offered to a linked copy (ADR 0004): what changed in its source since the version it
# is at, and where its cards will be, before anyone accepts it. Every member may look; accepting
# and detaching are edits like any other, posted to WorkflowEditsController, which only those who
# manage the organisation's workflows may make.
class WorkflowUpdatesController < ApplicationController
  def show
    @workflow = Workflow.active.where(organisation_id: Current.user.organisation_ids)
                        .find(params[:workflow_id])
    if !@workflow.update_offered?
      return redirect_to workflow_path(@workflow), notice: t('flash.workflows.up_to_date')
    end

    @source = @workflow.source
    @update = Workflow::Update.new(@workflow)
    @changes = @update.changes.to_a
    @manageable = @workflow.organisation.manages_workflows?(Current.user)
  end
end
