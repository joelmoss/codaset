# frozen_string_literal: true

require 'test_helper'

# A card page's panel refuses a move into a full status whose card limit blocks (Card::Actions), so
# it is stale whenever *another* card changes that status's count. Those writes signal the status's
# occupancy stream — one per project, since a limit counts one project's open cards — and never
# the other cards' own streams, which would be one XADD per card.
class Sync::OccupancySignalsTest < ActiveSupport::TestCase
  setup do
    Sync::Buffer.discard!
    Sync::Store.current.clear!
    @project = Project.create!(name: 'Board', organisation: organisations(:acme))
    @full = statuses(:acme_plan_todo)
    @full.update!(card_limit: 1, card_limit_blocks: true)
    @occupant = card(@full)
    @watcher = card(statuses(:acme_triage))
  end

  def card(status, project: @project)
    Card.create!(title: 'Card', type: :feature, creator: users(:one), project:,
                 organisation: organisations(:acme), state: status.id)
  end

  def occupancy(status = @full, project: @project)
    Sync::Streams.for_occupancy(status.id, project&.id)
  end

  def head_for(name) = Sync::Stream.head([name])[name]

  # Runs the block and answers whether the stream's head moved.
  def bumps?(name)
    before = head_for(name)
    yield
    head_for(name) != before
  end

  test 'a card leaving a status with a blocking limit signals its occupancy' do
    assert bumps?(occupancy) {
      Card::Move.call(card: @occupant, to: statuses(:acme_plan_doing), actor: users(:one))
    }
  end

  test 'a card arriving in it signals too, so a page can see the column fill' do
    @full.update!(card_limit: 2)

    assert bumps?(occupancy) {
      Card::Move.call(card: @watcher, to: @full, actor: users(:one))
    }
  end

  # A workflow draining a deleted status, or the `state=` attribute API, writes no command.
  test 'a system move signals the old occupancy only for the move' do
    assert bumps?(occupancy) {
      @occupant.record_transition!(statuses(:acme_plan_doing).id)
    }
    assert_not bumps?(occupancy) { @occupant.update!(title: 'Renamed') }
  end

  test 'a rolled-back system move leaves no occupancy signal for a later rename' do
    before = head_for(occupancy)
    Card.transaction do
      @occupant.record_transition!(statuses(:acme_plan_doing).id)
      raise ActiveRecord::Rollback
    end

    assert_equal before, head_for(occupancy)
    assert bumps?(Sync::Streams.for_record(@occupant.id)) { @occupant.update!(title: 'Renamed') }
    assert_equal before, head_for(occupancy)
  end

  test 'a card created in it with no project signals the occupancy of cards with none' do
    assert bumps?(occupancy(project: nil)) { card(@full, project: nil) }
  end

  test 'closing and reopening a card in it signal its occupancy' do
    assert bumps?(occupancy) {
      Card::Close.call(card: @occupant, outcome: outcomes(:acme_shipped), actor: users(:one))
    }
    assert bumps?(occupancy) { Card::Reopen.call(card: @occupant.reload, actor: users(:one)) }
  end

  test 'relocating a card out of its project signals the occupancy it left' do
    other = Project.create!(name: 'Elsewhere', organisation: organisations(:acme))

    assert bumps?(occupancy) {
      Card::Relocate.call(card: @occupant, actor: users(:one), project: other)
    }
  end

  # Deleting the project detaches its cards, so they leave its counts and join those of cards with
  # no project.
  test 'deleting the project signals the occupancy its cards leave and the one they join' do
    left = occupancy
    joined = occupancy(project: nil)
    before = Sync::Stream.head([left, joined])

    assert_predicate Projects::Destroy.call(project: @project, actor: nil), :ok?

    after = Sync::Stream.head([left, joined])
    assert_not_equal before[left], after[left], 'the project’s occupancy never moved'
    assert_not_equal before[joined], after[joined], 'the no-project occupancy never moved'
  end

  test 'destroying a card in it signals its occupancy' do
    assert bumps?(occupancy) { @occupant.destroy! }
  end

  # The other cards' pages hear it on the occupancy stream; their own streams stay put.
  test 'another card’s own stream does not move' do
    watcher = Sync::Streams.for_record(@watcher.id)

    assert_not bumps?(watcher) {
      Card::Move.call(card: @occupant, to: statuses(:acme_plan_doing), actor: users(:one))
    }
  end

  test 'a status without a blocking limit has no occupancy to signal' do
    unlimited = statuses(:acme_plan_doing)

    assert_not bumps?(occupancy(unlimited)) {
      Card::Move.call(card: @watcher, to: unlimited, actor: users(:one))
    }
  end

  test 'editing a card in it, without moving it, does not signal its occupancy' do
    assert_not bumps?(occupancy) { @occupant.update!(title: 'Renamed') }
  end

  # A limit counts one project's open cards, so a sibling project on the same workflow is not told.
  test 'occupancy is per project' do
    other = Project.create!(name: 'Elsewhere', organisation: organisations(:acme))

    assert_not bumps?(occupancy(project: other)) {
      Card::Move.call(card: @occupant, to: statuses(:acme_plan_doing), actor: users(:one))
    }
  end
end
