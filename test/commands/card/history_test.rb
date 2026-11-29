# frozen_string_literal: true

require 'test_helper'

# Card history beyond moves (ADR 0004: "history keeps both the action and its undo"): every close,
# with its outcome and whether it closed on arrival, every reopen, and the undos of both, each
# with who and when.
class Card::HistoryTest < ActiveSupport::TestCase
  setup do
    @card = Card.create!(title: 'Card', type: :feature, creator: users(:one),
                         organisation: organisations(:acme), state: statuses(:acme_plan_doing).id)
  end

  def entries = @card.events.oldest_first.map { [it.action, it.actor, it.details] }

  test 'a close records its outcome and who closed it, and a reopen who reopened it' do
    Card::Close.call(card: @card, outcome: outcomes(:acme_shipped), actor: users(:two))
    Card::Reopen.call(card: @card, actor: users(:one))

    assert_equal [
      ['close', users(:two), { 'outcome_id' => outcomes(:acme_shipped).id,
                               'outcome_name' => 'Shipped' }],
      ['reopen', users(:one), { 'outcome_id' => outcomes(:acme_shipped).id,
                                'outcome_name' => 'Shipped' }]
    ], entries
  end

  test 'a refused close or reopen records nothing' do
    Card::Reopen.call(card: @card, actor: users(:one))
    Card::Close.call(card: @card, outcome: outcomes(:globex_shipped), actor: users(:one))

    assert_empty @card.events
  end

  test 'a close on arrival is recorded as one, by whoever made the move' do
    statuses(:acme_plan_done).update!(closes_with_outcome: outcomes(:acme_shipped))

    Card::Move.call(card: @card, to: statuses(:acme_plan_done), actor: users(:two))

    assert_equal [['close', users(:two), { 'outcome_id' => outcomes(:acme_shipped).id,
                                           'outcome_name' => 'Shipped', 'on_arrival' => true }]],
                 entries
  end

  test 'undoing a close and a reopen is recorded as an undo' do
    Card::Close.call(card: @card, outcome: outcomes(:acme_shipped), actor: users(:one))
    Card::Undo.call(card: @card, actor: users(:two), action: 'close',
                    transition_id: @card.current_transition.id)
    Card::Undo.call(card: @card, actor: users(:one), action: 'reopen',
                    outcome_id: outcomes(:acme_shipped).id,
                    transition_id: @card.current_transition.id)

    assert_equal([['close', nil], ['reopen', true], ['close', true]],
                 @card.events.oldest_first.map { [it.action, it.details['undo']] })
    assert_equal [users(:one), users(:two), users(:one)], @card.events.oldest_first.map(&:actor)
  end

  test 'undoing a move that closed on arrival records its reopen as an undo' do
    statuses(:acme_plan_done).update!(closes_with_outcome: outcomes(:acme_shipped))
    Card::Move.call(card: @card, to: statuses(:acme_plan_done), actor: users(:one))

    Card::Undo.call(card: @card, actor: users(:one), action: 'move', reopen: true,
                    transition_id: @card.reload.current_transition.id,
                    status_id: statuses(:acme_plan_doing).id)

    assert_equal([['close', nil], ['reopen', true]],
                 @card.events.oldest_first.map { [it.action, it.details['undo']] })
  end

  def project(name)
    Project.create!(name:, organisation: organisations(:acme),
                    default_workflow: statuses(:acme_plan_doing).workflow)
  end

  # A relocation that keeps the status writes no transition, so the event is all that records it.
  # The projects are named by value, so a renamed or deleted project never rewrites the past.
  test 'a relocation records the projects it moved between, and who moved it' do
    platform = project('Platform')
    Card::Relocate.call(card: @card, actor: users(:two), project: platform)
    Card::Relocate.call(card: @card, actor: users(:one), project: nil)

    assert_equal [
      ['relocate', users(:two), { 'from_project_id' => nil, 'from_project_name' => nil,
                                  'to_project_id' => platform.id,
                                  'to_project_name' => 'Platform' }],
      ['relocate', users(:one), { 'from_project_id' => platform.id,
                                  'from_project_name' => 'Platform',
                                  'to_project_id' => nil, 'to_project_name' => nil }]
    ], entries
  end

  test 'a relocation that also changes status records the project change beside the move' do
    platform = project('Platform')

    Card::Relocate.call(card: @card, actor: users(:one), project: platform,
                        status: statuses(:acme_plan_done))

    assert_equal([%w[relocate Platform]],
                 @card.events.map { [it.action, it.details['to_project_name']] })
  end

  test 'a relocation within its project records no project change' do
    @card.update!(project: project('Platform'))

    Card::Relocate.call(card: @card, actor: users(:one), project: @card.project,
                        status: statuses(:acme_plan_done))

    assert_empty @card.events
  end

  test 'undoing a relocation is recorded as an undo' do
    platform = project('Platform')
    Card::Relocate.call(card: @card, actor: users(:one), project: platform)

    Card::Undo.call(card: @card, actor: users(:two), action: 'relocate', project_id: nil,
                    moved_project_id: platform.id, status_id: statuses(:acme_plan_doing).id,
                    transition_id: @card.reload.current_transition.id)

    recorded = @card.events.oldest_first.map do |event|
      [event.action, event.details['undo'], event.details['from_project_name']]
    end
    assert_equal [['relocate', nil, nil], ['relocate', true, 'Platform']], recorded
  end

  test 'history is append-only' do
    Card::Close.call(card: @card, outcome: outcomes(:acme_shipped), actor: users(:one))
    event = @card.events.sole

    assert_raises(ActiveRecord::ReadOnlyRecord) { event.update!(action: 'reopen') }
    assert_raises(ActiveRecord::ReadOnlyRecord) { event.destroy! }
  end
end
