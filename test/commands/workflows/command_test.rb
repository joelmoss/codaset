# frozen_string_literal: true

require 'test_helper'

class Workflows::CommandTest < ActiveSupport::TestCase
  setup do
    @workflow = workflows(:acme_delivery)
    @actor = users(:one)
  end

  test 'an edit is recorded in the workflow history with who made it' do
    result = Workflows::RenameWorkflow.call(workflow: @workflow, actor: @actor, name: 'Delivery')

    assert_predicate result, :ok?
    event = @workflow.events.first
    assert_equal @actor, event.actor
    assert_equal 'rename_workflow', event.action
    assert_equal 'renamed the workflow from Staged delivery to Delivery', event.description
  end

  test 'a refused edit changes nothing and records nothing' do
    result = nil
    assert_no_difference -> { WorkflowEvent.count } do
      result = Workflows::RenameWorkflow.call(workflow: @workflow, actor: @actor, name: ' ')
    end

    assert_predicate result, :refused?
    assert_equal :invalid, result.reason
    assert_equal 'Staged delivery', @workflow.reload.name
  end

  test 'an edit signals the organisation board, which every view of the workflow listens to' do
    Sync::Buffer.discard!
    Sync::Store.current.clear!
    stream = Sync::Streams.for_organisation_board(organisations(:acme).id)

    Workflows::RenameWorkflow.call(workflow: @workflow, actor: @actor, name: 'Delivery')

    assert_not_nil Sync::Stream.head([stream])[stream]
  end

  # A card page does not listen to the board stream, which every drop bumps, but its panel renders
  # what the workflow allows, so an edit reaches it through the organisation's own stream.
  test 'an edit signals the card pages of the organisation' do
    Sync::Buffer.discard!
    Sync::Store.current.clear!
    stream = Sync::Streams.for_organisation(organisations(:acme).id)

    Workflows::RenameWorkflow.call(workflow: @workflow, actor: @actor, name: 'Delivery')

    assert_not_nil Sync::Stream.head([stream])[stream]
  end

  test 'a member who is not an admin is refused, and nothing changes or is recorded' do
    result = nil
    assert_no_difference -> { WorkflowEvent.count } do
      result = Workflows::RenameWorkflow.call(workflow: @workflow, actor: users(:two),
                                              name: 'Delivery')
    end

    assert_equal :not_workflow_manager, result.reason
    assert_equal 'Staged delivery', @workflow.reload.name
  end

  test 'the organisation setting lets every member edit its workflows' do
    organisations(:acme).update!(members_manage_workflows: true)

    result = Workflows::RenameWorkflow.call(workflow: @workflow, actor: users(:two),
                                            name: 'Delivery')

    assert_predicate result, :ok?
  end
end
