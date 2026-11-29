# frozen_string_literal: true

require 'test_helper'

# New workflow and Duplicate, from the workflows list. What each makes is
# Workflows::CreateAndDuplicateTest's; this is the wiring.
class WorkflowDuplicatesControllerTest < ActionDispatch::IntegrationTest
  setup do
    sign_in_as(users(:one))
    @acme = organisations(:acme)
  end

  test 'the list offers New workflow for each organisation you manage, and Duplicate per row' do
    get workflows_path

    page = response.parsed_body
    form = page.at_css("form[action='#{workflows_path}']")
    assert_equal users(:one).organisations.select { it.manages_workflows?(users(:one)) }
                            .map(&:id).sort,
                 form.css('select[name=organisation_id] option').pluck('value').sort
    assert page.at_css("form[action='#{workflow_duplicate_path(workflows(:acme_delivery))}']")
  end

  test 'New workflow makes one in the organisation picked and opens its editor' do
    assert_difference -> { @acme.workflows.count } do
      post workflows_path, params: { organisation_id: @acme.id }
    end

    workflow = @acme.workflows.order(:created_at).last
    assert_redirected_to workflow_path(workflow)
    assert_equal I18n.t('flash.workflows.created', workflow: workflow.name), flash[:notice]
  end

  test 'Duplicate makes a copy and opens its editor' do
    post workflow_duplicate_path(workflows(:acme_delivery))

    copy = @acme.workflows.find_by!(name: I18n.t('workflows.duplicate_name',
                                                 name: workflows(:acme_delivery).name))
    assert_redirected_to workflow_path(copy)
  end

  test 'a member who does not manage workflows is refused, with the reason' do
    sign_in_as(users(:two))

    post workflow_duplicate_path(workflows(:acme_delivery))
    assert_redirected_to workflows_path
    assert_equal I18n.t('commands.refused.not_workflow_manager'), flash[:alert]

    post workflows_path, params: { organisation_id: @acme.id }
    assert_equal I18n.t('commands.refused.not_workflow_manager'), flash[:alert]
  end
end
