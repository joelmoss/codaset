# frozen_string_literal: true

require 'test_helper'

# A card's history number (ADR 0005): one more for every transition, a person's or the system's,
# and every close, reopen or relocation — and nothing else, so an Undo survives a teammate's reorder
# or edit. Each command answers the number it left the card at.
class Card::HistorySeqTest < ActiveSupport::TestCase
  setup do
    @project = Project.create!(name: 'Board', organisation: organisations(:acme))
    @elsewhere = Project.create!(name: 'Elsewhere', organisation: organisations(:acme))
    @card = card
  end

  def todo = statuses(:acme_plan_todo)
  def doing = statuses(:acme_plan_doing)

  def card(status = todo)
    Card.create!(title: 'Card', type: :feature, creator: users(:one), project: @project,
                 organisation: organisations(:acme), state: status.id)
  end

  def seq = @card.reload.history_seq

  test 'a close that wins the card lock invalidates a pending move' do
    close = lambda do
      Card::Close.call(card: Card.find(@card.id), actor: users(:one),
                       outcome: outcomes(:acme_shipped))
    end
    result = interleaving(Status, close) do
      Card::TakeAction.call(card: @card, actor: users(:one), verb: 'advance',
                            expected_history_seq: 0)
    end

    assert_equal :stale_history, result.reason
  end

  test 'recent activity follows changes and Undo but ignores reordering' do
    other = card
    args = { card: @card, actor: users(:one) }
    original = @card.activity_at
    travel 1.minute
    Card::Move.call(**args, to: todo, before: other.id)
    assert_equal original, @card.reload.activity_at

    moved = Card::Move.call(**args, to: doing)
    assert_equal Time.current, @card.reload.activity_at
    travel 1.minute
    Card::Edit.call(**args, title: 'Updated')
    assert_equal Time.current, @card.reload.activity_at
    travel 1.minute
    Card::Assign.call(**args, assignee: users(:two))
    assert_equal Time.current, @card.reload.activity_at
    travel 1.minute
    assert_predicate Card::Undo.call(**args, **moved.value.to_h), :ok?
    assert_equal Time.current, @card.reload.activity_at
    travel 1.minute
    Card::Close.call(**args, outcome: outcomes(:acme_shipped))
    assert_equal Time.current, @card.reload.activity_at
    travel 1.minute
    Card::Reopen.call(**args)
    assert_equal Time.current, @card.reload.activity_at
  end

  test 'a new card starts at nought' do
    assert_equal 0, seq
  end

  test 'a move counts one, and answers the number it left the card at' do
    result = Card::Move.call(card: @card, to: doing, actor: users(:one))

    assert_equal 1, seq
    assert_equal 1, result.value.seq
  end

  test 'a move that closes the card on arrival counts the move and the close' do
    statuses(:acme_build_done).update!(closes_with_outcome: outcomes(:acme_shipped))
    @card = card(statuses(:acme_build_doing))

    result = Card::Move.call(card: @card, to: statuses(:acme_build_done), actor: users(:one))

    assert_equal 2, seq
    assert_equal 2, result.value.seq
  end

  test 'a close and a reopen count one each' do
    closed = Card::Close.call(card: @card, outcome: outcomes(:acme_shipped), actor: users(:one))
    assert_equal 1, closed.value.seq

    reopened = Card::Reopen.call(card: @card, actor: users(:one))

    assert_equal 2, reopened.value.seq
    assert_equal 2, seq
  end

  test 'a relocation that only changes project counts one' do
    result = Card::Relocate.call(card: @card, actor: users(:one), project: @elsewhere)

    assert_equal 1, result.value.seq
    assert_equal 1, seq
  end

  test 'a system move records history and activity even after the assignee leaves' do
    Card::Move.call(card: @card, to: doing, actor: users(:one))
    @card.update!(assignee: users(:two))
    organisation_memberships(:two_acme).destroy!
    travel 1.minute

    Workflows::DeleteStatus.call(workflow: doing.workflow, actor: users(:one),
                                 status_id: doing.id, destination_id: todo.id)

    assert_equal todo, @card.reload.status
    assert_equal 2, seq
    assert_equal Time.current, @card.activity_at
  end

  test 'a reorder, an edit and an assignment count nothing' do
    other = card
    Card::Move.call(card: @card, to: todo, actor: users(:one), before: other.id)
    Card::Edit.call(card: @card, actor: users(:one), title: 'Renamed')
    Card::Assign.call(card: @card, actor: users(:one), assignee: users(:one))

    assert_equal 'Renamed', @card.reload.title
    assert_equal users(:one), @card.assignee
    assert_equal 0, seq
  end
end
