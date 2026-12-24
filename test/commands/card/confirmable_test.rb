# frozen_string_literal: true

require 'test_helper'

# Every way a person closes a card stops at open children until those exact children are confirmed.
class Card::ConfirmableTest < ActiveSupport::TestCase
  setup do
    @project = Project.create!(name: 'Board', organisation: organisations(:acme))
    @parent = card
    @children = Array.new(2) { child_of(@parent) }
    @shipped = outcomes(:acme_shipped)
    @done = statuses(:acme_plan_done).tap { it.update!(closes_with_outcome: @shipped) }
  end

  def card(status: statuses(:acme_plan_todo), project: @project)
    Card.create!(title: 'Card', type: :feature, creator: users(:one), project:,
                 organisation: organisations(:acme), state: status.id)
  end

  def child_of(parent)
    card.tap { Card::SetParent.call(card: it, actor: users(:one), parent:) }
  end

  def act(command, card = @parent, **) = command.call(card:, actor: users(:one), **)
  def close(**) = act(Card::Close, outcome: @shipped, **)
  def digest(result) = result.interpolations.fetch(:confirmation).digest

  def assert_asks_then_closes(command, card = @parent, **args)
    asked = act(command, card, **args)
    assert_equal :confirmation_needed, asked.reason
    assert_not card.reload.closed?
    assert_predicate act(command, card, **args, confirmed: digest(asked)), :ok?
    assert_predicate card.reload, :closed?
    asked.interpolations[:confirmation]
  end

  test 'closing asks about the open children only, in their order' do
    Card::Close.call(card: @children.first, actor: users(:one), outcome: @shipped)

    confirmation = assert_asks_then_closes(Card::Close, outcome: @shipped)
    assert_equal [@children.last.id], confirmation.open_children.map(&:id)
    assert_not @children.last.reload.closed?
    assert_equal @parent.id, @children.last.parent_id
  end

  test 'nothing is asked once every child is closed, whatever the outcome' do
    @children.each { act(Card::Close, it, outcome: outcomes(:acme_wont_do)) }

    assert_predicate close, :ok?
  end

  test 'an answer for other children asks again' do
    first = digest(close)
    child_of(@parent)

    asked = close(confirmed: first)
    assert_equal [:confirmation_needed, 3],
                 [asked.reason, asked.interpolations[:confirmation].open_children.size]
    # A different child in the same number counts too.
    Card::Close.call(card: @children.first, actor: users(:one), outcome: @shipped)
    child = @children.last
    second = digest(close)
    Card::Close.call(card: child, actor: users(:one), outcome: @shipped)
    Card::Reopen.call(card: @children.first.reload, actor: users(:one))
    assert_equal :confirmation_needed, close(confirmed: second).reason
  end

  test 'a move into a status that closes asks, and any other move does not' do
    assert_predicate act(Card::Move, to: statuses(:acme_plan_doing)), :ok?
    assert_asks_then_closes(Card::Move, to: @done)
  end

  test 'a relocation into a status that closes asks' do
    assert_asks_then_closes(Card::Relocate, project: nil, status: @done.id)
  end

  test 'confirming overrides no rule, which is given as the reason first' do
    @done.update!(requires_assignee: true)

    assert_equal :assignee_required, act(Card::Move, to: @done).reason
    assert_equal :assignee_required, act(Card::Move, to: @done, confirmed: 'anything').reason
  end

  test 'undoing a reopen closes the card again, so it asks and names the undo' do
    childless = card
    act(Card::Close, childless, outcome: @shipped)
    token = act(Card::Reopen, childless).value
    child_of(childless)

    confirmation = assert_asks_then_closes(Card::Undo, childless, **token.to_h)
    assert_equal ['undo', token.to_params],
                 [confirmation.perform, confirmation.params[:undo]]
  end

  test 'undoing a move back into a status that now closes asks' do
    token = act(Card::Move, to: statuses(:acme_plan_doing)).value
    statuses(:acme_plan_todo).update!(closes_with_outcome: @shipped)

    assert_asks_then_closes(Card::Undo, **token.to_h)
  end

  test 'a move the system makes closes nothing and is not asked about' do
    @parent.record_transition!(@done.id)

    assert_not @parent.reload.closed?
  end
end
