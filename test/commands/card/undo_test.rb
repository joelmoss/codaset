# frozen_string_literal: true

require 'test_helper'

# Undo runs the opposite command through the same rules (ADR 0004), so what each of those decides
# is its own test's. This covers what Undo adds: which command is the opposite, that it refuses a
# card whose history moved on since (ADR 0005), and that the two halves of undoing a closing move
# stand or fall together.
class Card::UndoTest < ActiveSupport::TestCase
  setup do
    @project = Project.create!(name: 'Board', organisation: organisations(:acme))
  end

  def todo = statuses(:acme_plan_todo)
  def doing = statuses(:acme_plan_doing)
  def done = statuses(:acme_plan_done)

  def card(status = todo)
    Card.create!(title: 'Card', type: :feature, creator: users(:one), project: @project,
                 organisation: organisations(:acme), state: status.id)
  end

  # Runs a command and answers the undo token it offered, as the undo bar would carry it.
  def act(command, **)
    result = command.call(actor: users(:one), **)
    assert_predicate result, :ok?
    result.value
  end

  def undo(card, token, actor: users(:one)) = Card::Undo.call(card:, actor:, **token.to_h)

  def close(card, outcome = outcomes(:acme_wont_do), actor: users(:one))
    Card::Close.call(card:, outcome:, actor:)
  end

  test 'undoing a move moves the card back, and history keeps both moves' do
    moving = card
    token = act(Card::Move, card: moving, to: doing)
    moved = moving.current_transition

    result = undo(moving, token)

    assert_predicate result, :ok?
    assert_equal todo, moving.reload.status
    assert_equal [todo.id, doing.id, todo.id], moving.transitions.map(&:to_state)
    assert_equal moved.id, moving.current_transition.metadata['undo_of']
  end

  # Card::Move's order — its workflow, shared, both statuses, then the card — so an undo and a
  # move cannot deadlock (ADR 0005).
  test 'undoing a move locks its workflow, both statuses, then the card' do
    moving = card
    token = act(Card::Move, card: moving, to: doing)
    locks = locks_taken { undo(moving, token) }

    assert_equal([['workflows', 'FOR SHARE'], ['statuses', 'FOR NO KEY UPDATE'],
                  ['statuses', 'FOR NO KEY UPDATE'], ['cards', 'FOR UPDATE']],
                 locks.first(4).map { [it.first, it.last] })
  end

  test 'undoing a move the card has moved on from since is refused' do
    moving = card
    token = act(Card::Move, card: moving, to: doing)
    Card::Move.call(card: moving, to: done, actor: users(:two))

    result = undo(moving, token)

    assert_equal :undo_stale, result.reason
    assert_equal done, moving.reload.status
  end

  test 'undoing a move the rules now refuse says why, and changes nothing' do
    moving = card
    token = act(Card::Move, card: moving, to: doing)
    todo.update!(requires_assignee: true)

    result = undo(moving, token)

    assert_equal :assignee_required, result.reason
    assert_equal doing, moving.reload.status
  end

  test 'undoing a move that closed the card on arrival reopens it and moves it back' do
    statuses(:acme_build_done).update!(closes_with_outcome: outcomes(:acme_shipped))
    moving = card(statuses(:acme_build_doing))
    token = act(Card::Move, card: moving, to: statuses(:acme_build_done))
    assert_predicate moving.reload, :closed?
    assert token.reopen

    result = undo(moving, token)

    assert_predicate result, :ok?
    assert_not_predicate moving.reload, :closed?
    assert_equal statuses(:acme_build_doing), moving.status
  end

  # Undo skips the reopen's card limit only because the move back then takes the card out of what
  # the limit counts. An edited token that names the status the card is already in would reopen it
  # and leave it there — so the limit applies, as it does to any reopen.
  test 'an undo that reopens a card without moving it on answers to a blocking card limit' do
    closed = card(doing)
    Card::Close.call(card: closed, outcome: outcomes(:acme_shipped), actor: users(:one))
    card(doing)
    doing.update!(card_limit: 1, card_limit_blocks: true)

    edited = Card::UndoToken.new(action: 'move', status_id: doing.id, reopen: true,
                                 seq: closed.reload.history_seq)

    result = undo(closed, edited)

    assert_equal :limit_reached, result.reason
    assert_predicate closed.reload, :closed?
  end

  test 'a refused move back leaves a card closed on arrival closed' do
    statuses(:acme_build_done).update!(closes_with_outcome: outcomes(:acme_shipped))
    moving = card(statuses(:acme_build_doing))
    token = act(Card::Move, card: moving, to: statuses(:acme_build_done))
    statuses(:acme_build_doing).update!(requires_assignee: true)

    result = undo(moving, token)

    assert_equal :assignee_required, result.reason
    assert_predicate moving.reload, :closed?
  end

  # Somebody reopening it and closing it again leaves it closed, just as the move left it — but
  # not by the move, so the move's undo must not reopen their close.
  test 'undoing a move that closed on arrival, closed again by somebody since, is refused' do
    statuses(:acme_build_done).update!(closes_with_outcome: outcomes(:acme_shipped))
    moving = card(statuses(:acme_build_doing))
    token = act(Card::Move, card: moving, to: statuses(:acme_build_done))
    Card::Reopen.call(card: moving, actor: users(:two))
    close(moving, outcomes(:acme_duplicate), actor: users(:two))

    result = undo(moving, token)

    assert_equal :undo_stale, result.reason
    assert_equal outcomes(:acme_duplicate), moving.reload.outcome
    assert_equal statuses(:acme_build_done), moving.status
  end

  test 'undoing a close reopens the card, and undoing a reopen closes it as it was' do
    closing = card
    closed = close(closing)

    assert_predicate undo(closing, closed.value), :ok?
    assert_not_predicate closing.reload, :closed?

    closing = card
    close(closing)
    token = act(Card::Reopen, card: closing)

    assert_predicate undo(closing, token), :ok?
    assert_equal outcomes(:acme_wont_do), closing.reload.outcome
  end

  # The token names the outcome by id; it is looked up, and Close looks it up again, only once the
  # workflow is shared, so an outcome removed the moment that lock was granted is refused.
  test 'undoing a reopen whose outcome was removed meanwhile is refused' do
    reopening = card
    close(reopening)
    token = act(Card::Reopen, card: reopening)
    remove = lambda do
      Workflows::RemoveOutcome.call(workflow: reopening.workflow,
                                    actor: organisations(:acme).creator,
                                    outcome_id: outcomes(:acme_wont_do).id)
    end

    result = interleaving(Workflow, remove) { undo(reopening, token) }

    assert_equal :outcome_unavailable, result.reason
    assert_not_predicate reopening.reload, :closed?
  end

  test 'undoing a close somebody reopened and closed again since is refused' do
    closing = card
    token = close(closing).value
    Card::Reopen.call(card: closing, actor: users(:two))
    close(closing, outcomes(:acme_duplicate), actor: users(:two))

    result = undo(closing, token)

    assert_equal :undo_stale, result.reason
    assert_equal outcomes(:acme_duplicate), closing.reload.outcome
  end

  test 'undoing a reopen somebody closed and reopened again since is refused' do
    reopening = card
    close(reopening)
    token = act(Card::Reopen, card: reopening)
    close(reopening, outcomes(:acme_duplicate), actor: users(:two))
    Card::Reopen.call(card: reopening, actor: users(:two))

    result = undo(reopening, token)

    assert_equal :undo_stale, result.reason
    assert_not_predicate reopening.reload, :closed?
  end

  # Like a move's undo, a reopen's is stale once somebody has moved the card on: closing it again
  # would close work at a place the person never saw it.
  test 'undoing a reopen of a card somebody has moved since is refused' do
    reopening = card
    close(reopening)
    token = act(Card::Reopen, card: reopening)
    Card::Move.call(card: reopening, to: doing, actor: users(:two))

    result = undo(reopening, token)

    assert_equal :undo_stale, result.reason
    assert_not_predicate reopening.reload, :closed?
  end

  # Nobody chose it, but the card is somewhere else now all the same.
  test 'undoing a close after a system move is refused' do
    closing = card(doing)
    token = close(closing).value
    Workflows::DeleteStatus.call(workflow: doing.workflow, actor: users(:one),
                                 status_id: doing.id, destination_id: todo.id)

    result = undo(closing, token)

    assert_equal :undo_stale, result.reason
    assert_predicate closing.reload, :closed?
  end

  test 'an undo already used is stale when it is sent again' do
    moving = card
    token = act(Card::Move, card: moving, to: doing)
    assert_predicate undo(moving, token), :ok?

    result = undo(moving, token)

    assert_equal :undo_stale, result.reason
    assert_equal todo, moving.reload.status
  end

  # A reorder, an edit and an assignment change nothing an Undo puts back.
  test 'an undo survives a teammate reordering, editing and assigning the card' do
    moving = card
    neighbour = card(doing)
    token = act(Card::Move, card: moving, to: doing)
    Card::Move.call(card: moving, to: doing, before: neighbour.id, actor: users(:two))
    Card::Edit.call(card: moving, title: 'Renamed', actor: users(:two))
    Card::Assign.call(card: moving, assignee: users(:two), actor: users(:two))

    result = undo(moving, token)

    assert_predicate result, :ok?
    assert_equal todo, moving.reload.status
    assert_equal 'Renamed', moving.title
  end

  test 'undoing a close of a card somebody already reopened is refused' do
    closing = card

    assert_equal :not_closed, undo(closing, Card::UndoToken.new(action: 'close', seq: 0)).reason
  end

  test 'an undo that names no history number is refused as stale' do
    closing = card
    close(closing)

    assert_equal :undo_stale, undo(closing, Card::UndoToken.new(action: 'close')).reason
    assert_predicate closing.reload, :closed?
  end

  test 'an undo of something it does not know is refused' do
    assert_equal :undo_unknown, undo(card, Card::UndoToken.new(action: 'assign')).reason
  end
end
