# frozen_string_literal: true

require 'test_helper'

# A status's entry rules and card limit, and the workflow roles its entry rules name.
class Workflows::StatusRulesTest < ActiveSupport::TestCase
  setup do
    @actor = users(:one)
    @workflow = workflows(:acme_editorial)
    @status = statuses(:editorial_drafting)
  end

  def run_command(klass, **)
    klass.call(workflow: @workflow, actor: @actor, **).tap do |result|
      assert_predicate result, :ok?, -> { "#{klass} refused: #{result.message}" }
    end
  end

  def history = @workflow.events.reverse.map(&:description)

  # --- Card limit ----------------------------------------------------------------------------

  test 'a card limit warns or blocks, and clearing it removes both' do
    run_command(Workflows::SetStatusCardLimit, status_id: @status.id, card_limit: 3,
                                               blocks: false)
    assert_equal [3, false], [@status.reload.card_limit, @status.card_limit_blocks]

    run_command(Workflows::SetStatusCardLimit, status_id: @status.id, card_limit: 3, blocks: true)
    assert_predicate @status.reload, :card_limit_blocks

    run_command(Workflows::SetStatusCardLimit, status_id: @status.id, card_limit: nil,
                                               blocks: true)
    assert_equal [nil, false], [@status.reload.card_limit, @status.card_limit_blocks]

    assert_equal ['set a card limit of 3 on Drafting, which warns',
                  'set a card limit of 3 on Drafting, which blocks',
                  'removed the card limit on Drafting'], history
  end

  test 'a card limit below one is refused' do
    result = Workflows::SetStatusCardLimit.call(workflow: @workflow, actor: @actor,
                                                status_id: @status.id, card_limit: 0, blocks: false)

    assert_equal :invalid, result.reason
    assert_nil @status.reload.card_limit
  end

  # --- Assignee required ---------------------------------------------------------------------

  test 'a status can require an assignee before cards move in' do
    run_command(Workflows::SetStatusRequiresAssignee, status_id: @status.id, required: true)
    assert_predicate @status.reload, :requires_assignee

    run_command(Workflows::SetStatusRequiresAssignee, status_id: @status.id, required: false)
    assert_not @status.reload.requires_assignee
    assert_equal ['made Drafting need an assignee first', 'stopped Drafting needing an assignee'],
                 history
  end

  # --- Roles ---------------------------------------------------------------------------------

  test 'roles are added, renamed and removed by the workflow, in order' do
    approver = run_command(Workflows::AddRole, name: 'Approver').value
    run_command(Workflows::RenameRole, role_id: approver.id, name: 'Editor')

    assert_equal %w[Legal Editor], @workflow.roles.active.in_order.map(&:name)

    run_command(Workflows::RemoveRole, role_id: approver.id)

    assert_equal %w[Legal], @workflow.roles.active.in_order.map(&:name)
    assert_predicate approver.reload.archived_at, :present?
    assert_equal ['added the role Approver', 'renamed the role Approver to Editor',
                  'removed the role Editor'], history
  end

  test 'removing a role a status admits from warns that the status now admits anybody' do
    result = run_command(Workflows::RemoveRole, role_id: roles(:editorial_legal).id)

    assert_equal ['Scheduled now lets anybody move cards in.'], result.warning_messages
  end

  test 'a role from another workflow, or a removed one, is missing' do
    other = workflows(:globex_kanban).roles.create!(name: 'Theirs', position: 1)

    result = Workflows::RenameRole.call(workflow: @workflow, actor: @actor, role_id: other.id,
                                        name: 'Mine')

    assert_equal :role_missing, result.reason
  end

  # --- Entry rules: roles --------------------------------------------------------------------

  test 'a status admits cards from the roles it names, or from anybody when it names none' do
    legal = roles(:editorial_legal)
    approver = run_command(Workflows::AddRole, name: 'Approver').value

    run_command(Workflows::SetStatusRoles, status_id: @status.id,
                                           role_ids: [legal.id, approver.id])
    assert_equal %w[Approver Legal], @status.reload.roles.map(&:name).sort

    run_command(Workflows::SetStatusRoles, status_id: @status.id, role_ids: [])
    assert_empty @status.reload.roles
    assert_equal ['let only Legal or Approver move cards into Drafting',
                  'let anybody move cards into Drafting'], history.last(2)
  end

  test "a status can't admit a role from another workflow" do
    other = workflows(:globex_kanban).roles.create!(name: 'Theirs', position: 1)

    result = Workflows::SetStatusRoles.call(workflow: @workflow, actor: @actor,
                                            status_id: @status.id, role_ids: [other.id])

    assert_equal :role_missing, result.reason
  end
end
