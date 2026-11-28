# frozen_string_literal: true

require 'application_system_test_case'

# The editor's movement panel and entry rules through the real script: each click posts a command
# in the background and the page morphs to the server's render, flow diagram included.
class WorkflowEditorRulesTest < ApplicationSystemTestCase
  setup do
    @organisation = Organisation.create!(name: 'Acme', creator: ada)
    OrganisationMembership.create!(user: ada, organisation: @organisation)
    @workflow = Workflow.create!(organisation: @organisation, name: 'Small team')
    @statuses = [%w[Backlog not_started], %w[Doing in_progress], %w[Done done]]
                .each_with_index.to_h do |(name, category), index|
      [name, @workflow.statuses.create!(name:, category:, colour: 'blue', position: index + 1)]
    end
    @workflow.outcomes.create!(name: 'Completed', success: true, position: 1)
  end

  def ada = @ada ||= User.create!(email_address: 'ada.lovelace@example.com')
  def cell(from, to) = "[data-move='#{@statuses[from].id} #{@statuses[to].id}']"

  def open_editor
    sign_in(page, ada)
    visit workflow_path(@workflow)
    page.assert_selector 'sync-stream[data-sync-status="live"]'
  end

  test 'restricting movement draws the allowed moves, and clearing them warns' do
    open_editor
    within('#movement') { click_on 'Restricted' }

    assert_selector "#{cell('Backlog', 'Done')}[aria-pressed=true]"
    within('#movement') { click_on 'Clear' }
    assert_selector '#flow [data-kind=warn]', text: "3 statuses can't be left or reached."

    find(cell('Backlog', 'Doing')).click
    assert_selector "#{cell('Backlog', 'Doing')}[aria-pressed=true]"
    assert_equal [[@statuses['Backlog'].id, @statuses['Doing'].id]],
                 @workflow.allowed_moves.pluck(:from_status_id, :to_status_id)
  end

  test 'a role added to the workflow can be required to move cards into a status' do
    open_editor
    within('#roles') do
      fill_in placeholder: 'New role', with: 'Legal'
      click_on 'Add role'
    end

    doing = "#status-#{@statuses['Doing'].id}"
    within(doing) { click_on 'Legal' }
    assert_selector "#{doing} [data-role-chip][aria-pressed=true]", text: 'Legal'
    assert_equal %w[Legal], @statuses['Doing'].reload.roles.map(&:name)
  end
end
