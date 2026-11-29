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
    assert_match I18n.t('workflow_events.rename_status', from: 'On hold', to: 'Parked'),
                 page.at_css('[data-history]').text
  end

  test "the editor carries its script's failure messages from the locale file" do
    get workflow_path(@workflow)

    editor = response.parsed_body.at_css('workflow-editor')
    assert_equal I18n.t('workflows.editor.failed'), editor['data-failed']
    assert_equal I18n.t('workflows.editor.offline'), editor['data-offline']
  end

  test "each form posts its command's parameters by their own names" do
    get workflow_path(@workflow)

    form = response.parsed_body.at_css('form[data-edit=rename_status]')
    assert_equal statuses(:acme_triage).id, form.at_css('input[name=status_id]')&.[]('value')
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

  test "each status row shows its entry rules and card limit, and the workflow's roles" do
    statuses(:editorial_drafting).update!(card_limit: 4, card_limit_blocks: true,
                                          requires_assignee: true)

    get workflow_path(workflows(:acme_editorial))

    page = response.parsed_body
    scheduled = page.at_css("#status-#{statuses(:editorial_scheduled).id}")
    assert_equal %w[Legal], scheduled.css('[data-role-chip][aria-pressed=true]').map(&:text)
    drafting = page.at_css("#status-#{statuses(:editorial_drafting).id}")
    assert_equal '4', drafting.at_css('input[name=card_limit]')['value']
    assert_equal '1', drafting.at_css('select[name=blocks] option[selected]')['value']
    assert_equal 'true', drafting.at_css('[data-rule=assignee]')['aria-checked']
    assert_equal %w[Legal], page.css('#roles li input[name=name]').pluck('value')
  end

  test "each role lists the organisation's members, pressed for those who hold it" do
    get workflow_path(workflows(:acme_editorial))

    role = response.parsed_body.at_css("#role-#{roles(:editorial_legal).id}")
    chips = role.css('[data-holder-chip]').to_h { [it.text, it['aria-pressed']] }
    assert_equal({ 'one@example.com' => 'true', 'two@example.com' => 'false' }, chips)
    form = role.css('form[data-edit=set_role_holder]').last
    assert_equal [users(:two).id, '1'],
                 [form.at_css('input[name=user_id]')['value'],
                  form.at_css('input[name=held]')['value']]
  end

  test "someone who doesn't manage the workflow sees it with every control disabled" do
    get workflow_path(workflows(:acme_editorial))
    assert_nil response.parsed_body.at_css('fieldset[data-editable][disabled]')

    sign_in_as(users(:two))
    get workflow_path(workflows(:acme_editorial))

    page = response.parsed_body
    assert page.at_css('fieldset[data-editable][disabled]')
    assert_equal I18n.t('workflows.read_only'), page.at_css('[data-read-only]').text
  end

  test 'the list offers archiving only for workflows you manage, and the preview refuses others' do
    sign_in_as(users(:two))
    get workflows_path

    archive = new_workflow_archive_path(@workflow)
    assert_empty response.parsed_body.css("a[href='#{archive}']")
    assert response.parsed_body.at_css("a[href='#{new_workflow_archive_path(
      workflows(:globex_kanban)
    )}']")

    get archive
    assert_redirected_to workflow_path(@workflow)
    assert_equal I18n.t('commands.refused.not_workflow_manager'), flash[:alert]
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
