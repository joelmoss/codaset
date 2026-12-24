# frozen_string_literal: true

require 'test_helper'

# Which child an agent working through a parent is given, and claiming it.
class Card::NextChildTest < ActiveSupport::TestCase
  setup do
    @parent = card('Parent')
    @one, @two, @three = %w[One Two Three].map { |title| child(title) }
  end

  def todo = statuses(:acme_plan_todo)
  def doing = statuses(:acme_plan_doing)
  def me = users(:one)

  def card(title, status: todo, **)
    Card.create!(title:, type: :feature, creator: me, organisation: organisations(:acme),
                 state: status.id, **)
  end

  def child(title, **)
    card(title, **).tap { act(Card::SetParent, it, parent: @parent) }
  end

  def act(command, card, **) = command.call(card: Card.find(card.id), actor: me, **)

  def request(statuses: [todo], start: nil)
    [{ workflow_id: todo.workflow_id, status_ids: statuses.map(&:id), start_status_id: start&.id }]
  end

  def next_child(**) = Card::NextChild.new(Card.find(@parent.id), actor: me, eligible: request(**))

  def claim(child, eligible: request)
    act(Card::ClaimNextChild, @parent, child_id: child.id, eligible:)
  end

  test 'is the first open, unassigned, unblocked child in an eligible status, in order' do
    act(Card::ReorderChild, @parent, child_id: @three.id, before: @one.id)
    assert_equal @three, next_child.card

    act(Card::Close, @three, outcome: outcomes(:acme_wont_do))
    act(Card::Assign, @one, assignee: users(:two))
    assert_equal @two, next_child.card
    act(Card::AddBlocker, @two, blocker: card('Blocker'))
    found = next_child
    assert_nil found.card
    assert_equal({ closed: 1, assigned: 1, blocked: 1 }, found.skipped)
  end

  test 'a status counts only by its id, and one not named is skipped' do
    todo.update!(name: 'Ready to start')
    found = next_child(statuses: [doing])

    assert_nil found.card
    assert_equal({ status_not_eligible: 3 }, found.skipped)
  end

  test 'skips and reports a workflow the request leaves out' do
    other = bug_triage
    elsewhere = card('Elsewhere', status: other.entry_status, starting_workflow_id: other.id)
    act(Card::SetParent, elsewhere, parent: @parent)
    act(Card::ReorderChild, @parent, child_id: elsewhere.id, before: @one.id)

    found = next_child
    assert_equal [@one, [other], { workflow_not_given: 1 }],
                 [found.card, found.workflows_not_given, found.skipped]
  end

  test 'a start is judged as it would be once the card is the caller’s' do
    doing.update!(requires_assignee: true)
    assert_equal @one, next_child(start: doing).card

    doing.update!(card_limit: 1, card_limit_blocks: true)
    card('In the way', status: doing, assignee: me)
    found = next_child(start: doing)
    assert_nil found.card
    assert_equal({ cannot_start: 3 }, found.skipped)
    assert_equal @one, next_child.card
  end

  test 'a card already in the status to start in is passed over, for there is no move to make' do
    act(Card::Move, @one, to: doing)
    found = next_child(statuses: [todo, doing], start: doing)

    assert_equal [@two, { cannot_start: 1 }], [found.card, found.skipped]
  end

  test 'finding changes nothing' do
    assert_no_difference(['CardEvent.count', 'Transition.count']) do
      found = next_child(start: doing).card
      assert_nil found.assignee_id
      assert_not found.changed?
    end
    assert_nil @one.reload.assignee_id
  end

  test 'claims the card, and starts nothing' do
    result = claim(@one)

    assert_equal @one, result.value
    assert_equal [me, todo.id], [@one.reload.assignee, @one.current_state]
  end

  test 'claims only the card that is still first, and never another' do
    assert_equal :next_child_changed, claim(@two).reason
    act(Card::Assign, @one, assignee: users(:two))
    assert_equal :next_child_changed, claim(@one).reason
    assert_equal :child_gone, claim(@parent).reason
    assert_nil @two.reload.assignee_id
  end
end
