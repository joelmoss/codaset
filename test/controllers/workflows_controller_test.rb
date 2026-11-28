# frozen_string_literal: true

require 'test_helper'

class WorkflowsControllerTest < ActionDispatch::IntegrationTest
  setup do
    sign_in_as(users(:one))
    @workflow = workflows(:acme_delivery)
  end

  test 'the editor shows the flow, the statuses in board order and the history' do
    Workflows::RenameStatus.call(workflow: @workflow, actor: users(:one),
                                 status_id: statuses(:acme_on_hold).id, name: 'Parked')

    get workflow_path(@workflow)

    assert_response :success
    page = response.parsed_body
    assert_equal statuses(:acme_triage).id, page.at_css('[data-flow-node]')['data-status']
    assert_equal ['Triage', 'To do', 'Doing', 'Done', 'To do', 'Doing', 'Done', 'Parked'],
                 page.css('[data-status-row] input[name=name]').pluck('value')
    assert_match 'renamed On hold to Parked', page.at_css('[data-history]').text
  end

  test 'a restricted workflow shows its allowed moves in the grid and the flow' do
    editorial = workflows(:acme_editorial)

    get workflow_path(editorial)

    page = response.parsed_body
    cell = page.at_css("[data-move='#{statuses(:editorial_pitches).id} " \
                       "#{statuses(:editorial_commissioned).id}']")
    assert_equal 'true', cell['aria-pressed']
    assert_equal 11, page.css('[data-move][aria-pressed=true]').size
    assert_includes page.at_css('workflow-flow').text, 'Allowed move'
  end

  test 'a restricted workflow with no moves warns of the statuses cards cannot leave' do
    editorial = workflows(:acme_editorial)
    editorial.allowed_moves.delete_all

    get workflow_path(editorial)

    assert_includes response.parsed_body.css('[data-flow-node]').map(&:text).join, 'No way out'
  end

  test 'a free workflow shows no grid' do
    get workflow_path(@workflow)

    assert_empty response.parsed_body.css('[data-move]')
  end

  test "a workflow of an organisation you don't belong to is not found" do
    get workflow_path(workflows(:globex_kanban))

    assert_response :not_found
  end

  test 'lists the workflows of your organisations' do
    get workflows_path

    assert_response :success
    assert_match workflow_path(@workflow), response.body
    assert_no_match workflow_path(workflows(:globex_kanban)), response.body
  end
end
