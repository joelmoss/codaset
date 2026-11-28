# frozen_string_literal: true

require 'test_helper'

# Close, Reopen and Assign: each changes only the fields it names, refuses with a reason rather
# than raising, and acts for the actor it is given rather than for `Current`.
class Card::ClosureAndAssignTest < ActiveSupport::TestCase
  setup do
    @card = Card.create!(title: 'Card', type: :feature, creator: users(:one),
                         organisation: organisations(:acme), state: statuses(:acme_plan_doing).id)
  end

  def stranger = User.create!(email_address: 'stranger@example.com')

  test 'close records the outcome, when and by whom, and keeps the status' do
    result = Card::Close.call(card: @card, outcome: outcomes(:acme_shipped), actor: users(:two))

    assert_predicate result, :ok?
    @card.reload
    assert_equal outcomes(:acme_shipped), @card.outcome
    assert_equal users(:two), @card.closed_by
    assert_predicate @card, :closed?
    assert_equal statuses(:acme_plan_doing), @card.status
  end

  test 'close refuses a closed card, and an outcome of another workflow' do
    foreign = Card::Close.call(card: @card, outcome: outcomes(:globex_shipped), actor: users(:one))
    assert_equal :outcome_unavailable, foreign.reason.key

    Card::Close.call(card: @card, outcome: outcomes(:acme_shipped), actor: users(:one))
    again = Card::Close.call(card: @card, outcome: outcomes(:acme_wont_do), actor: users(:one))
    assert_equal :already_closed, again.reason.key
    assert_equal outcomes(:acme_shipped), @card.reload.outcome
  end

  test 'reopen clears the closure and nothing else' do
    Card::Close.call(card: @card, outcome: outcomes(:acme_shipped), actor: users(:one))

    assert_predicate Card::Reopen.call(card: @card, actor: users(:one)), :ok?
    @card.reload
    assert_not_predicate @card, :closed?
    assert_nil @card.outcome
    assert_nil @card.closed_by
    assert_equal statuses(:acme_plan_doing), @card.status

    assert_equal :not_closed, Card::Reopen.call(card: @card, actor: users(:one)).reason.key
  end

  test 'assign sets and clears the assignee' do
    assert_predicate Card::Assign.call(card: @card, assignee: users(:two), actor: users(:one)), :ok?
    assert_equal users(:two), @card.reload.assignee

    assert_predicate Card::Assign.call(card: @card, assignee: nil, actor: users(:one)), :ok?
    assert_nil @card.reload.assignee
  end

  test 'assign refuses somebody outside the card organisation' do
    result = Card::Assign.call(card: @card, assignee: stranger, actor: users(:one))

    assert_equal :not_a_member, result.reason.key
    assert_nil @card.reload.assignee
  end

  test 'each refuses an actor who cannot see the card' do
    outsider = stranger

    assert_equal :not_visible, Card::Close.call(card: @card, outcome: outcomes(:acme_shipped),
                                                actor: outsider).reason.key
    assert_equal :not_visible, Card::Reopen.call(card: @card, actor: outsider).reason.key
    assert_equal :not_visible, Card::Assign.call(card: @card, assignee: nil, actor: outsider)
                                           .reason.key
  end

  test 'a command writes only its own fields over a stale copy of the card' do
    stale = Card.find(@card.id)
    @card.update!(title: 'Renamed elsewhere')

    Card::Assign.call(card: stale, assignee: users(:two), actor: users(:one))

    assert_equal 'Renamed elsewhere', @card.reload.title
  end
end
