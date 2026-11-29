# frozen_string_literal: true

require 'test_helper'

# A linked copy's editor renders its source's name and version, and whether an update is offered
# (Components::Workflow::Editor::Link), but it subscribes through Sync::BoardChannel, which streams
# only its viewer's organisation board streams — and the copy's viewers need not belong to the
# source's organisation. So a change to the source signals each copy's organisation board too.
#
# User two is in Acme and Globex, so links Globex's workflow into Acme.
class Sync::LinkedCopySignalsTest < ActiveSupport::TestCase
  setup do
    @grace = users(:two)
    @globex = organisations(:globex)
    @source = workflows(:globex_kanban)
    @spare = Workflow.create_from_template!(:team_kanban, organisation: @globex)
    Workflows::SetSharing.call(workflow: @source, actor: @grace, sharing: 'organisations')
    @copy = Workflows::LinkCopy.call(workflow: @source, organisation: organisations(:acme),
                                     actor: @grace).value
    Sync::Buffer.discard!
    Sync::Store.current.clear!
  end

  def copy_board = Sync::Streams.for_organisation_board(@copy.organisation_id)

  def head_for(name) = Sync::Stream.head([name])[name]

  # Runs the block and answers whether the stream's head moved.
  def bumps?(name)
    before = head_for(name)
    yield
    head_for(name) != before
  end

  test 'a new version of the source signals the board stream of each organisation with a copy' do
    status = @source.statuses.active.in_board_order.first

    assert bumps?(copy_board) {
      Workflows::RenameStatus.call(workflow: @source, actor: @grace, status_id: status.id,
                                   name: 'Up next')
    }
  end

  # Not a new version, but the copy is no longer offered updates, which its banner says.
  test 'the source no longer being shared signals the copies too' do
    assert bumps?(copy_board) {
      Workflows::SetSharing.call(workflow: @source, actor: @grace, sharing: 'private')
    }
  end

  test 'the source being archived signals the copies too' do
    assert bumps?(copy_board) {
      assert_predicate Workflows::ArchiveWorkflow.call(workflow: @source, actor: @grace,
                                                       replacement_id: @spare.id), :ok?
    }
  end

  # Destroying the source's organisation nullifies the copies' link before the source's own signal
  # is built, so the copies are read on the way out.
  test 'the source being destroyed with its organisation signals the copies too' do
    assert bumps?(copy_board) { @globex.destroy! }
  end

  test 'a workflow that is not the copy’s source does not signal the copy’s organisation' do
    assert_not bumps?(copy_board) {
      Workflows::RenameWorkflow.call(workflow: @spare, actor: @grace, name: 'Spare')
    }
  end
end
