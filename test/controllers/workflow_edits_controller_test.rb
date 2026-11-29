# frozen_string_literal: true

require 'test_helper'

# The editor's one write path: a command by name. The commands themselves are tested in
# test/commands; this covers the wiring — params in, a command run as the signed-in user, its result
# out.
class WorkflowEditsControllerTest < ActionDispatch::IntegrationTest
  setup do
    sign_in_as(users(:one))
    @workflow = workflows(:acme_delivery)
    @status = statuses(:acme_build_doing)
  end

  test 'runs the named command as the signed-in user and returns to the editor' do
    post workflow_edits_path(@workflow),
         params: { command: 'rename_status', status_id: @status.id, name: 'Building' }

    assert_redirected_to workflow_path(@workflow, anchor: "status-#{@status.id}")
    assert_equal 'Building', @status.reload.name
    assert_equal users(:one), @workflow.events.first.actor
  end

  test 'a refusal comes back as the reason' do
    Card.create!(title: 'Held', type: :bug, creator: users(:one),
                 organisation: organisations(:acme), state: statuses(:acme_on_hold).id)

    post workflow_edits_path(@workflow),
         params: { command: 'delete_status', status_id: statuses(:acme_on_hold).id },
         headers: { 'Accept' => 'application/json' }

    assert_response :unprocessable_content
    assert_equal I18n.t('commands.refused.destination_needed'), response.parsed_body['message']
  end

  test "a member who doesn't manage the organisation's workflows is refused" do
    sign_in_as(users(:two))

    post workflow_edits_path(@workflow),
         params: { command: 'rename_status', status_id: @status.id, name: 'Building' },
         headers: { 'Accept' => 'application/json' }

    assert_response :unprocessable_content
    assert_equal I18n.t('commands.refused.not_workflow_manager'),
                 response.parsed_body['message']
  end

  test 'an admin gives a role to a member, back on the roles panel' do
    post workflow_edits_path(workflows(:acme_editorial)),
         params: { command: 'set_role_holder', role_id: roles(:editorial_legal).id,
                   user_id: users(:two).id, held: '1' }

    assert_redirected_to workflow_path(workflows(:acme_editorial), anchor: 'roles')
    assert_includes roles(:editorial_legal).role_holders.map(&:organisation_membership),
                    organisation_memberships(:two_acme)
  end

  test 'warnings come back with an accepted edit' do
    Card.create!(title: 'Busy', type: :bug, creator: users(:one),
                 organisation: organisations(:acme), state: @status.id)

    post workflow_edits_path(@workflow),
         params: { command: 'change_status_category', status_id: @status.id, category: 'waiting' },
         headers: { 'Accept' => 'application/json' }

    assert_response :success
    warning = I18n.t('commands.warnings.category_changed_with_cards', count: 1, status: 'Doing')
    assert_equal [warning], response.parsed_body['warnings']
  end

  test 'typed parameters are coerced from the form' do
    post workflow_edits_path(@workflow),
         params: { command: 'set_status_final', status_id: statuses(:acme_plan_done).id,
                   final: '1' }
    post workflow_edits_path(@workflow),
         params: { command: 'move_status', status_id: @status.id, offset: '-1' }

    assert_predicate statuses(:acme_plan_done).reload, :final?
    assert_equal 5, @status.reload.position
  end

  test 'the grid stops a move with a boolean from the form' do
    editorial = workflows(:acme_editorial)
    from = statuses(:editorial_pitches)
    to = statuses(:editorial_commissioned)

    post workflow_edits_path(editorial),
         params: { command: 'set_allowed_move', from_status_id: from.id, to_status_id: to.id,
                   allowed: '0' }

    assert_redirected_to workflow_path(editorial, anchor: 'movement')
    assert_not editorial.allowed_moves.exists?(from_status: from, to_status: to)
  end

  test 'a blank card limit clears it, and role ids arrive as a list' do
    editorial = workflows(:acme_editorial)
    status = statuses(:editorial_drafting)
    status.update!(card_limit: 3)

    post workflow_edits_path(editorial),
         params: { command: 'set_status_card_limit', status_id: status.id, card_limit: '',
                   blocks: '1' }
    post workflow_edits_path(editorial),
         params: { command: 'set_status_roles', status_id: status.id,
                   role_ids: [roles(:editorial_legal).id] }

    assert_nil status.reload.card_limit
    assert_equal [roles(:editorial_legal)], status.roles.to_a
  end

  test 'no role ids lets anybody in' do
    editorial = workflows(:acme_editorial)
    status = statuses(:editorial_scheduled)

    post workflow_edits_path(editorial),
         params: { command: 'set_status_roles', status_id: status.id }

    assert_empty status.reload.roles
  end

  test 'an unknown command is refused' do
    post workflow_edits_path(@workflow), params: { command: 'destroy_everything' },
                                         headers: { 'Accept' => 'application/json' }

    assert_response :unprocessable_content
  end

  test "you can't edit a workflow of an organisation you don't belong to" do
    post workflow_edits_path(workflows(:globex_kanban)),
         params: { command: 'rename_workflow', name: 'Mine' }

    assert_response :not_found
    assert_equal 'Team kanban', workflows(:globex_kanban).reload.name
  end
end
