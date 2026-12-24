# frozen_string_literal: true

require 'test_helper'

# Every way a person starts a card stops at open blockers until those exact blockers are confirmed.
class Card::StartBlockedTest < ActiveSupport::TestCase
  setup do
    @project = Project.create!(name: 'Board', organisation: organisations(:acme))
    @card = card
    @blocker = card
    block(@card, @blocker)
  end

  def todo = statuses(:acme_plan_todo)
  def doing = statuses(:acme_plan_doing)
  def shipped = outcomes(:acme_shipped)

  def card(status = todo)
    Card.create!(title: 'Card', type: :feature, creator: users(:one), project: @project,
                 organisation: organisations(:acme), state: status.id)
  end

  def block(card, blocker)
    Card::AddBlocker.call(card: Card.find(card.id), actor: users(:one), blocker:)
  end

  def act(command, card = @card, **)
    command.call(card: Card.find(card.id), actor: users(:one), **)
  end

  def assert_asks_then_starts(command, card = @card, **args)
    asked = act(command, card, **args)
    assert_equal :confirmation_needed, asked.reason
    confirmation = asked.interpolations[:confirmation]
    assert_equal [@blocker.id], confirmation.open_blockers.map(&:id)
    assert_predicate act(command, card, **args, confirmed: confirmation.digest), :ok?
    assert_equal ['in_progress', nil],
                 [Card.find(card.id).status.category, Card.find(card.id).closed_at]
    confirmation
  end

  test 'a move, advance and relocation into In progress ask' do
    assert_asks_then_starts(Card::Move, to: doing)

    other = card
    block(other, @blocker)
    assert_equal :confirmation_needed,
                 act(Card::TakeAction, other, verb: 'advance', expected_history_seq: 0).reason
    assert_asks_then_starts(Card::Relocate, other, project: nil, status: doing.id)
  end

  test 'resuming asks, though it was under way before it paused' do
    moving = card(doing)
    block(moving, @blocker)
    act(Card::Move, moving, to: statuses(:acme_on_hold))

    assert_asks_then_starts(Card::Move, moving, to: doing)
  end

  test 'reopening straight into In progress asks, and so does undoing its close' do
    closed = card(doing)
    block(closed, @blocker)
    token = act(Card::Close, closed, outcome: shipped).value

    confirmation = assert_asks_then_starts(Card::Undo, closed, **token.to_h)
    assert_equal 'undo', confirmation.perform
    act(Card::Close, closed, outcome: shipped)
    assert_asks_then_starts(Card::Reopen, closed)
  end

  test 'undoing a move back into In progress asks, reopened by the undo or not' do
    under_way = card(doing)
    block(under_way, @blocker)
    token = act(Card::Move, under_way, to: todo).value
    assert_asks_then_starts(Card::Undo, under_way, **token.to_h)

    closing = Status.create!(workflow: doing.workflow, name: 'Shipping', category: :in_progress,
                             colour: 'blue', position: 90, closes_with_outcome: shipped)
    token = act(Card::Move, under_way, to: closing).value
    assert_predicate Card.find(under_way.id), :closed?
    assert_asks_then_starts(Card::Undo, under_way, **token.to_h)
  end

  test 'what does not start it is not asked about' do
    under_way = card(doing)
    block(under_way, @blocker)
    reviewing = Status.create!(workflow: doing.workflow, name: 'Review', category: :in_progress,
                               colour: 'blue', position: 90)

    [act(Card::Move, under_way, to: reviewing), act(Card::Move, under_way, to: reviewing),
     act(Card::Edit, title: 'Renamed'), act(Card::Assign, assignee: users(:one)),
     act(Card::Move, to: statuses(:acme_on_hold)), act(Card::Move, to: todo)].each do |result|
      assert_predicate result, :ok?
    end
    @card.reload.record_transition!(doing.id)
    assert_equal doing.id, @card.current_state
  end

  test 'only open blockers count, and an answer for others asks again' do
    seen = act(Card::Move, to: doing).interpolations[:confirmation].digest
    another = card
    block(@card, another)
    assert_equal :confirmation_needed, act(Card::Move, to: doing, confirmed: seen).reason

    [@blocker, another].each { act(Card::Close, it, outcome: outcomes(:acme_wont_do)) }
    assert_predicate act(Card::Move, to: doing), :ok?
  end

  test 'a confirmation stands in for no rule' do
    seen = act(Card::Move, to: doing).interpolations[:confirmation].digest
    doing.update!(requires_assignee: true)

    assert_equal :assignee_required, act(Card::Move, to: doing, confirmed: seen).reason
  end

  test 'an action that starts and closes asks once, about both' do
    child = card
    act(Card::SetParent, child, parent: @card)
    doing.update!(closes_with_outcome: shipped)

    confirmation = act(Card::Move, to: doing).interpolations[:confirmation]
    assert_equal([[@blocker.id], [child.id]],
                 [confirmation.open_blockers, confirmation.open_children].map { it.map(&:id) })
    assert_predicate act(Card::Move, to: doing, confirmed: confirmation.digest), :ok?
    assert_predicate Card.find(@card.id), :closed?
  end

  test 'deleting a blocker needs the cards it would unblock to have been seen' do
    still_blocked = card
    block(still_blocked, @blocker)
    block(still_blocked, card)
    finished = card
    block(finished, @blocker)
    act(Card::Close, finished, outcome: shipped)
    assert_equal [@card, finished].to_set, Card::Destroy.unblocks(@blocker).to_set

    delete = lambda do |digest|
      act(Card::Destroy, @blocker, title_digest: Card::Destroy.title_digest(@blocker),
                                   unblocked_digest: digest)
    end
    assert_equal :unblocked_changed_before_delete, delete.call(nil).reason
    assert_predicate delete.call(Card::Destroy.unblocked_digest(@blocker)), :ok?
    assert Card.exists?(@card.id)
  end

  test 'a closed blocker unblocks nothing when deleted' do
    act(Card::Close, @blocker, outcome: shipped)

    assert_empty Card::Destroy.unblocks(@blocker.reload)
  end
end
