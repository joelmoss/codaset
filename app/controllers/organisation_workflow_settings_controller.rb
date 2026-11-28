# frozen_string_literal: true

# Whether every member of an organisation may manage its workflows, or only its admins (ADR 0004).
# One switch on the organisation's settings page, written through
# Organisations::SetMembersManageWorkflows, which decides who may flip it.
class OrganisationWorkflowSettingsController < ApplicationController
  def update
    organisation = Current.user.organisations.find(params[:organisation_id])
    enabled = ActiveModel::Type::Boolean.new.cast(params[:members_manage_workflows]) || false
    result = Organisations::SetMembersManageWorkflows.call(organisation:, actor: Current.user,
                                                           enabled:)
    if result.ok?
      flash[:notice] = t("flash.organisation_workflow_settings.update.#{enabled ? 'on' : 'off'}")
    else
      flash[:alert] = result.message
    end
    redirect_to edit_organisation_path(organisation, anchor: 'workflows')
  end
end
