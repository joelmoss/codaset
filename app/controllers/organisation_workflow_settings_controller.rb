# frozen_string_literal: true

# Whether every member of an organisation may manage its workflows, or only its admins (ADR 0004).
# One switch on the organisation's settings page, written through
# Organisations::SetMembersManageWorkflows, which decides who may flip it.
class OrganisationWorkflowSettingsController < ApplicationController
  def update
    organisation = Current.user.organisations.find(params[:organisation_id])
    enabled = boolean_param(:members_manage_workflows)
    result = Organisations::SetMembersManageWorkflows.call(organisation:, actor: Current.user,
                                                           enabled:)
    # Someone who may not change it has no such section to go back to.
    redirect_after_command(result, to: settings_organisation_path(organisation, 'workflows'),
                                   refused_to: edit_organisation_path(organisation),
                                   status: :found) do
      t("flash.organisation_workflow_settings.update.#{enabled ? 'on' : 'off'}")
    end
  end
end
