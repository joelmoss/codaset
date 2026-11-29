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
    assert_equal :outcome_unavailable, foreign.reason

    Card::Close.call(card: @card, outcome: outcomes(:acme_shipped), actor: users(:one))
    again = Card::Close.call(card: @card, outcome: outcomes(:acme_wont_do), actor: users(:one))
    assert_equal :already_closed, again.reason
    assert_equal outcomes(:acme_shipped), @card.reload.outcome
  end

  # The outcome is one of the workflow's, so the workflow is shared before the card, as a move
  # shares it (ADR 0005): removing the outcome waits for the close, or the close for the removal.
  test 'close shares the workflow before locking the card' do
    locks = locks_taken do
      Card::Close.call(card: @card, outcome: outcomes(:acme_shipped), actor: users(:one))
    end

    assert_equal [['workflows', @card.workflow.id, 'FOR SHARE'],
                  ['cards', @card.id, 'FOR UPDATE']], locks.first(2)
  end

  # The outcome the person picked was read before any lock; removed the moment the workflow's was
  # granted — deleted, being unused, or archived, being some other card's — it is refused, never
  # written as a dangling reference or an archived outcome.
  test 'close refuses an outcome removed the moment the workflow lock was granted' do
    shipped = outcomes(:acme_shipped)
    held = Card.create!(title: 'Held', type: :feature, creator: users(:one),
                        organisation: organisations(:acme), state: statuses(:acme_plan_doing).id)
    [[outcomes(:acme_wont_do), nil], [shipped, held]].each do |outcome, holder|
      holder&.update_columns(outcome_id: outcome.id, closed_at: Time.current) # rubocop:disable Rails/SkipsModelValidations
      remove = lambda do
        Workflows::RemoveOutcome.call(workflow: Workflow.find(outcome.workflow_id),
                                      actor: organisations(:acme).creator, outcome_id: outcome.id)
      end

      result = interleaving(Workflow, remove) do
        Card::Close.call(card: Card.find(@card.id), outcome:, actor: users(:one))
      end

      assert_equal :outcome_unavailable, result.reason
      assert_not_predicate @card.reload, :closed?
    end
  end

  # A reopened card counts toward its status's limit again, so it answers to it as a move in would,
  # under the same locks: the workflow shared, the status, then the card (ADR 0005).
  test 'reopen locks the workflow, the status and then the card' do
    Card::Close.call(card: @card, outcome: outcomes(:acme_shipped), actor: users(:one))

    locks = locks_taken { Card::Reopen.call(card: @card, actor: users(:one)) }

    doing = statuses(:acme_plan_doing)
    assert_equal [['workflows', doing.workflow_id, 'FOR SHARE'],
                  ['statuses', doing.id, 'FOR NO KEY UPDATE'],
                  ['cards', @card.id, 'FOR UPDATE']], locks.first(3)
  end

  test 'reopen is refused at a blocking card limit, and warns over one that does not block' do
    doing = statuses(:acme_plan_doing)
    Card::Close.call(card: @card, outcome: outcomes(:acme_shipped), actor: users(:one))
    Card.create!(title: 'Other', type: :feature, creator: users(:one),
                 organisation: organisations(:acme), state: doing.id)
    doing.update!(card_limit: 1, card_limit_blocks: true)

    refused = Card::Reopen.call(card: @card, actor: users(:one))
    assert_equal :limit_reached, refused.reason
    assert_predicate @card.reload, :closed?

    doing.update!(card_limit_blocks: false)
    warned = Card::Reopen.call(card: @card, actor: users(:one))
    assert_predicate warned, :ok?
    assert_equal [:over_limit], warned.warnings.map(&:first)
  end

  test 'reopen clears the closure and nothing else' do
    Card::Close.call(card: @card, outcome: outcomes(:acme_shipped), actor: users(:one))

    assert_predicate Card::Reopen.call(card: @card, actor: users(:one)), :ok?
    @card.reload
    assert_not_predicate @card, :closed?
    assert_nil @card.outcome
    assert_nil @card.closed_by
    assert_equal statuses(:acme_plan_doing), @card.status

    assert_equal :not_closed, Card::Reopen.call(card: @card, actor: users(:one)).reason
  end

  test 'assign sets and clears the assignee' do
    assert_predicate Card::Assign.call(card: @card, assignee: users(:two), actor: users(:one)), :ok?
    assert_equal users(:two), @card.reload.assignee

    assert_predicate Card::Assign.call(card: @card, assignee: nil, actor: users(:one)), :ok?
    assert_nil @card.reload.assignee
  end

  test 'assign refuses somebody outside the card organisation' do
    result = Card::Assign.call(card: @card, assignee: stranger, actor: users(:one))

    assert_equal :not_a_member, result.reason
    assert_nil @card.reload.assignee
  end

  test 'each refuses an actor who cannot see the card' do
    outsider = stranger

    assert_equal :not_visible, Card::Close.call(card: @card, outcome: outcomes(:acme_shipped),
                                                actor: outsider).reason
    assert_equal :not_visible, Card::Reopen.call(card: @card, actor: outsider).reason
    assert_equal :not_visible, Card::Assign.call(card: @card, assignee: nil, actor: outsider)
                                           .reason
  end

  test 'a command writes only its own fields over a stale copy of the card' do
    stale = Card.find(@card.id)
    @card.update!(title: 'Renamed elsewhere')

    Card::Assign.call(card: stale, assignee: users(:two), actor: users(:one))

    assert_equal 'Renamed elsewhere', @card.reload.title
  end
end
