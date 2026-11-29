# frozen_string_literal: true

require 'test_helper'

# Undo runs the opposite command through the same rules (ADR 0004), so what each of those decides
# is its own test's. This covers what Undo adds: which command is the opposite, that it refuses a
# card that changed since, and that the two halves of undoing a closing move stand or fall together.
class Card::UndoTest < ActiveSupport::TestCase
  setup do
    @project = Project.create!(name: 'Board', organisation: organisations(:acme))
  end

  def todo = statuses(:acme_plan_todo)
  def doing = statuses(:acme_plan_doing)

  def card(status = todo)
    Card.create!(title: 'Card', type: :feature, creator: users(:one), project: @project,
                 organisation: organisations(:acme), state: status.id)
  end

  def undo(card, actor: users(:one), **) = Card::Undo.call(card:, actor:, **)

  test 'undoing a move moves the card back, and history keeps both moves' do
    moving = card
    Card::Move.call(card: moving, to: doing, actor: users(:one))
    moved = moving.current_transition

    result = undo(moving, action: 'move', transition_id: moved.id, status_id: todo.id)

    assert_predicate result, :ok?
    assert_equal todo, moving.reload.status
    assert_equal [todo.id, doing.id, todo.id], moving.transitions.map(&:to_state)
    assert_equal moved.id, moving.current_transition.metadata['undo_of']
  end

  # Card::Move's order — both statuses, then the card — so an undo and a move cannot deadlock.
  test 'undoing a move locks both statuses before the card' do
    moving = card
    Card::Move.call(card: moving, to: doing, actor: users(:one))
    moved = moving.current_transition
    locks = []
    callback = lambda do |*, payload|
      sql = payload[:sql]
      locks << [sql[/FROM "(\w+)"/, 1], sql[/FOR (NO KEY )?UPDATE/]] if sql.include?(' FOR ')
    end

    ActiveSupport::Notifications.subscribed(callback, 'sql.active_record') do
      undo(moving, action: 'move', transition_id: moved.id, status_id: todo.id)
    end

    assert_equal ([['statuses', 'FOR NO KEY UPDATE']] * 2) + [['cards', 'FOR UPDATE']],
                 locks.first(3)
  end

  test 'undoing a move the card has moved on from since is refused' do
    moving = card
    Card::Move.call(card: moving, to: doing, actor: users(:one))
    moved = moving.current_transition
    Card::Move.call(card: moving, to: statuses(:acme_plan_done), actor: users(:two))

    result = undo(moving, action: 'move', transition_id: moved.id, status_id: todo.id)

    assert_equal :undo_stale, result.reason
    assert_equal statuses(:acme_plan_done), moving.reload.status
  end

  test 'undoing a move the rules now refuse says why, and changes nothing' do
    moving = card
    Card::Move.call(card: moving, to: doing, actor: users(:one))
    todo.update!(requires_assignee: true)

    result = undo(moving, action: 'move', transition_id: moving.current_transition.id,
                          status_id: todo.id)

    assert_equal :assignee_required, result.reason
    assert_equal doing, moving.reload.status
  end

  test 'undoing a move that closed the card on arrival reopens it and moves it back' do
    statuses(:acme_build_done).update!(closes_with_outcome: outcomes(:acme_shipped))
    moving = card(statuses(:acme_build_doing))
    Card::Move.call(card: moving, to: statuses(:acme_build_done), actor: users(:one))
    assert_predicate moving.reload, :closed?

    result = undo(moving, action: 'move', transition_id: moving.current_transition.id,
                          status_id: statuses(:acme_build_doing).id, reopen: true)

    assert_predicate result, :ok?
    assert_not_predicate moving.reload, :closed?
    assert_equal statuses(:acme_build_doing), moving.status
  end

  test 'a refused move back leaves a card closed on arrival closed' do
    statuses(:acme_build_done).update!(closes_with_outcome: outcomes(:acme_shipped))
    moving = card(statuses(:acme_build_doing))
    Card::Move.call(card: moving, to: statuses(:acme_build_done), actor: users(:one))
    statuses(:acme_build_doing).update!(requires_assignee: true)

    result = undo(moving, action: 'move', transition_id: moving.current_transition.id,
                          status_id: statuses(:acme_build_doing).id, reopen: true)

    assert_equal :assignee_required, result.reason
    assert_predicate moving.reload, :closed?
  end

  test 'undoing a close reopens the card, and undoing a reopen closes it as it was' do
    closing = card
    Card::Close.call(card: closing, outcome: outcomes(:acme_wont_do), actor: users(:one))

    assert_predicate undo(closing, action: 'close', transition_id: closing.current_transition.id),
                     :ok?
    assert_not_predicate closing.reload, :closed?

    result = undo(closing, action: 'reopen', outcome_id: outcomes(:acme_wont_do).id,
                           transition_id: closing.current_transition.id)
    assert_predicate result, :ok?
    assert_equal outcomes(:acme_wont_do), closing.reload.outcome
  end

  test 'undoing a close of a card somebody already reopened is refused' do
    closing = card

    assert_equal :not_closed,
                 undo(closing, action: 'close', transition_id: closing.current_transition.id).reason
  end

  # Like a move's undo, a reopen's is stale once somebody has moved the card on: closing it again
  # would close work at a place the person never saw it.
  test 'undoing a reopen of a card somebody has moved since is refused' do
    reopening = card
    Card::Close.call(card: reopening, outcome: outcomes(:acme_wont_do), actor: users(:one))
    Card::Reopen.call(card: reopening, actor: users(:one))
    reopened_at = reopening.reload.current_transition.id
    Card::Move.call(card: reopening, to: doing, actor: users(:two))

    result = undo(reopening, action: 'reopen', outcome_id: outcomes(:acme_wont_do).id,
                             transition_id: reopened_at)

    assert_equal :undo_stale, result.reason
    assert_not_predicate reopening.reload, :closed?
  end

  test 'a close or reopen undo that names no transition is refused as stale' do
    closing = card
    Card::Close.call(card: closing, outcome: outcomes(:acme_wont_do), actor: users(:one))

    assert_equal :undo_stale, undo(closing, action: 'close').reason
    assert_predicate closing.reload, :closed?
  end

  test 'an undo of something it does not know is refused' do
    assert_equal :undo_unknown, undo(card, action: 'assign').reason
  end
end
