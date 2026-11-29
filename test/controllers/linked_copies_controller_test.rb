# frozen_string_literal: true

require 'test_helper'

# The gallery, the linked-copy editor and an offered update, as the web app wires them to the
# commands (ADR 0004, #89). The rules themselves are Workflows::LinkedCopiesTest's.
class LinkedCopiesControllerTest < ActionDispatch::IntegrationTest
  setup do
    sign_in_as(users(:one))
    @personal = workflows(:personal_one_todo)
    @acme = organisations(:acme)
  end

  def share(workflow = @personal, sharing = 'organisations')
    Workflows::SetSharing.call(workflow:, actor: users(:one), sharing:)
  end

  def linked_copy
    share
    Workflows::LinkCopy.call(workflow: @personal, organisation: @acme, actor: users(:one)).value
  end

  test 'the gallery offers the templates and workflows shared from your organisations' do
    share

    get new_linked_copy_path(organisation_id: @acme.id)

    assert_response :success
    page = response.parsed_body
    names = page.css('[data-gallery-option]').map { it.at_css('[data-gallery-name]').text }
    assert_equal Workflow::Template::ALL.values.map(&:name), names.first(9)
    assert_includes names, 'Simple to-do'
    assert page.at_css("input[name=workflow_id][value='#{@personal.id}']")
  end

  test 'picking a workflow from the gallery links a copy into the organisation' do
    share

    assert_difference -> { @acme.workflows.count } do
      post linked_copies_path, params: { organisation_id: @acme.id, workflow_id: @personal.id }
    end

    copy = @acme.workflows.order(:created_at).last
    assert_redirected_to workflow_path(copy)
    assert_equal @personal, copy.source
  end

  test 'a workflow not shared with you is refused' do
    post linked_copies_path, params: { organisation_id: @acme.id, workflow_id: @personal.id }

    assert_redirected_to new_linked_copy_path(organisation_id: @acme.id)
    assert_equal I18n.t('commands.refused.workflow_not_shared'), flash[:alert]
  end

  test 'a linked copy editor says what it is linked to, offers Detach, and locks the rest' do
    copy = linked_copy

    get workflow_path(copy)

    page = response.parsed_body
    assert_match "Linked to #{@personal.name}", page.at_css('[data-linked]').text
    assert page.at_css('[data-linked] form[data-edit=detach]')
    assert page.at_css('form[data-edit=rename_status] fieldset[disabled]')
    assert_nil page.at_css('form[data-edit=recolour_status] fieldset[disabled]')
    assert_nil page.at_css('form[data-edit=set_sharing]')
  end

  test 'an offered update links from the editor to its preview, which accepts it' do
    copy = linked_copy
    Workflows::RenameStatus.call(workflow: @personal, actor: users(:one),
                                 status_id: statuses(:personal_one_todo).id, name: 'Next')

    get workflow_path(copy)
    assert response.parsed_body.at_css("[data-linked] a[href='#{workflow_update_path(copy)}']")

    get workflow_update_path(copy)
    page = response.parsed_body
    expected = I18n.t('workflow_events.rename_status', from: 'To do', to: 'Next').upcase_first
    assert_match expected, page.at_css('[data-changes]').text
    assert_no_match users(:one).email_address, page.at_css('[data-changes]').text
    form = page.at_css('form[data-accept]')
    assert_equal @personal.reload.version.to_s, form.at_css('input[name=version]')['value']

    post workflow_edits_path(copy), params: { command: 'accept_update',
                                              version: @personal.version }
    assert_equal 'Next', copy.statuses.find_by(source_id: statuses(:personal_one_todo).id).name
  end

  test 'a member who does not manage workflows sees the update but cannot accept it' do
    copy = linked_copy
    Workflows::RenameWorkflow.call(workflow: @personal, actor: users(:one), name: 'Mine')
    sign_in_as(users(:two))

    get workflow_update_path(copy)

    assert_response :success
    assert_nil response.parsed_body.at_css('form[data-accept] button:not([disabled])')
  end

  test 'the workflows list marks a linked copy, a shared workflow and an update available' do
    copy = linked_copy
    Workflows::RenameWorkflow.call(workflow: @personal, actor: users(:one), name: 'Mine')

    get workflows_path

    page = response.parsed_body
    copy_row = page.at_css("a[href='#{workflow_path(copy)}']").parent
    assert_match 'Linked copy', copy_row.text
    assert copy_row.at_css("a[href='#{workflow_update_path(copy)}']")
    assert_match 'Shared', page.at_css("a[href='#{workflow_path(@personal)}']").parent.text
  end

  test 'sharing is set from the editor' do
    post workflow_edits_path(@personal), params: { command: 'set_sharing', sharing: 'public' }

    assert_predicate @personal.reload, :sharing_public?
  end

  test 'a new organisation picks its starting workflow from the templates' do
    get new_organisation_path
    page = response.parsed_body
    assert_equal 'team_kanban',
                 page.at_css('input[name="organisation[starting_template]"][checked]')['value']

    post organisations_path, params: { organisation: { name: 'Initech',
                                                       starting_template: 'support' } }

    workflow = Organisation.find_by!(name: 'Initech').default_workflow
    assert_equal Workflow::Template.fetch(:support).workflow, workflow.source
  end
end
