# frozen_string_literal: true

require 'application_system_test_case'

# New workflow, end to end in a real browser: Ada makes a blank workflow in Acme from the
# workflows list, shapes it in the editor, and puts it to use on a project, whose board then
# shows it.
class NewWorkflowTest < ApplicationSystemTestCase
  setup do
    @acme = Organisation.create!(name: 'Acme', creator: ada)
    OrganisationMembership.create!(user: ada, organisation: @acme, admin: true)
    todo = Workflow::Template.fetch(:simple_todo).create_for!(organisation: @acme)
    @project = Project.create!(name: 'Recruiting', organisation: @acme, default_workflow: todo)
  end

  def ada = @ada ||= User.create!(email_address: 'ada.lovelace@example.com')

  test 'a new workflow is made from the list, edited, and used on a project' do
    sign_in(page, ada)
    visit workflows_path
    select 'Acme', from: 'Organisation for the new workflow'
    click_on 'New workflow'

    assert_text I18n.t('flash.workflows.created', workflow: I18n.t('workflows.new_name'))
    page.assert_selector 'sync-stream[data-sync-status="live"]'
    workflow = @acme.workflows.find_by!(name: I18n.t('workflows.new_name'))
    field = find("[data-status-row] input[name=name][value='In progress']")
    field.set('Interviewing')
    field.send_keys(:tab)
    assert_selector "[data-status-row] input[name=name][value='Interviewing']"
    assert_text I18n.t('workflow_events.rename_status', from: 'In progress', to: 'Interviewing')
    assert_selector '[data-flow-node]', text: 'Interviewing'

    visit settings_organisation_project_path(@acme, @project, 'workflows')
    select workflow.name, from: 'Also use'
    click_on 'Add workflow'
    visit cards_path(project_id: @project.id, workflow_id: workflow.id)

    assert_selector 'kanban-column h3', text: /Interviewing/i
    columns = all('kanban-column h3').map { it[:textContent].strip }
    assert_equal ['Triage', 'Not started', 'Interviewing', 'Waiting', 'Done'], columns
  end
end
