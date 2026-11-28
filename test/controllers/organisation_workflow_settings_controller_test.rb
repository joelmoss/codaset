# frozen_string_literal: true

require 'test_helper'

# The wiring for the organisation's workflow setting: params in, the command run as the signed-in
# user, back to the organisation's settings with its outcome. The rules are the command's.
class OrganisationWorkflowSettingsControllerTest < ActionDispatch::IntegrationTest
  setup do
    @acme = organisations(:acme)
  end

  test 'an admin lets every member manage workflows' do
    sign_in_as(users(:one))

    patch organisation_workflow_setting_path(@acme), params: { members_manage_workflows: '1' }

    assert_redirected_to edit_organisation_path(@acme, anchor: 'workflows')
    assert_equal I18n.t('flash.organisation_workflow_settings.update.on'), flash[:notice]
    assert_predicate @acme.reload, :members_manage_workflows?
  end

  test 'a member who is not an admin is refused with the reason' do
    sign_in_as(users(:two))

    patch organisation_workflow_setting_path(@acme), params: { members_manage_workflows: '1' }

    assert_redirected_to edit_organisation_path(@acme, anchor: 'workflows')
    assert_equal I18n.t('commands.refused.not_admin'), flash[:alert]
    assert_not_predicate @acme.reload, :members_manage_workflows?
  end

  test 'an organisation you do not belong to is not found' do
    sign_in_as(users(:one))

    patch organisation_workflow_setting_path(organisations(:globex)),
          params: { members_manage_workflows: '1' }

    assert_response :not_found
  end
end
