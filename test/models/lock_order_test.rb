# frozen_string_literal: true

require 'test_helper'

# The one lock order (ADR 0005): workflows, projects, statuses, cards, each in id order.
class LockOrderTest < ActiveSupport::TestCase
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

  test 'takes workflows, projects, statuses and cards in that order, each in id order' do
    cards = [card, card]
    workflow = workflows(:acme_delivery)

    locks = locks_taken do
      LockOrder.scope do
        LockOrder.lock!(cards: cards.reverse, statuses: [done, todo, doing], projects: [@project],
                        shared: [workflow])
      end
    end

    expected = [['workflows', workflow.id, 'FOR SHARE'],
                ['projects', @project.id, 'FOR NO KEY UPDATE'],
                *[todo, doing, done].map(&:id).sort.map { ['statuses', it, 'FOR NO KEY UPDATE'] },
                *cards.map(&:id).sort.map { ['cards', it, 'FOR UPDATE'] }]
    assert_equal expected, locks
  end

  test 'refuses to lock a status once a card is held' do
    moving = card

    LockOrder.scope do
      LockOrder.lock!(cards: [moving])

      assert_raises(LockOrder::OutOfOrder) { LockOrder.lock!(statuses: [todo]) }
    end
  end

  test 'refuses a lower id than one already held at the same level' do
    low, high = [todo, doing].sort_by(&:id)

    LockOrder.scope do
      LockOrder.lock!(statuses: [high])

      assert_raises(LockOrder::OutOfOrder) { LockOrder.lock!(statuses: [low]) }
    end
  end

  test 'locking a row again that is already held is no inversion' do
    moving = card

    LockOrder.scope do
      LockOrder.lock!(statuses: [todo, doing], cards: [moving])

      assert_nothing_raised { LockOrder.lock!(statuses: [doing, todo], cards: [moving]) }
    end
  end

  test 'a shared workflow lock is never upgraded' do
    workflow = workflows(:acme_delivery)

    LockOrder.scope do
      LockOrder.lock!(shared: [workflow])

      assert_raises(LockOrder::OutOfOrder) { LockOrder.lock!(workflows: [workflow]) }
    end
  end

  # Nobody else can see a row this transaction inserted, so it is held by construction.
  test 'a status created inside the scope counts as held' do
    LockOrder.scope do
      LockOrder.lock!(statuses: [todo, doing, done])
      # The lowest id there is, so only being held already can keep it from being an inversion.
      created = workflows(:acme_delivery).statuses.create!(
        id: '00000000-0000-7000-8000-000000000001', name: 'New', category: :not_started,
        position: 99, colour: 'grey'
      )

      assert_nothing_raised { LockOrder.lock!(statuses: [created]) }
    end
  end

  # The transition write is the primitive's too: inside a command it locks the card's statuses
  # before the card, and a writer that locked the card first is caught, not left to deadlock.
  test 'a transition written inside a scope locks its statuses before the card' do
    moving = card

    locks = locks_taken { LockOrder.scope { moving.transition_to!(doing.id) } }

    expected = [todo, doing].map(&:id).sort.map { ['statuses', it, 'FOR NO KEY UPDATE'] } +
               [['cards', moving.id, 'FOR UPDATE']]
    assert_equal expected, locks.first(3)
  end

  test 'a transition after its card was locked without its statuses is refused' do
    moving = card

    LockOrder.scope do
      LockOrder.lock!(cards: [moving])

      assert_raises(LockOrder::OutOfOrder) { moving.transition_to!(doing.id) }
    end
  end

  test 'the bulk walk yields only cards still at the statuses it expects, in id order' do
    staying = [card, card]
    leaving = card
    seen = []

    LockOrder.scope do
      LockOrder.lock!(statuses: [todo])
      interleaving(Card, -> { Card.find(leaving.id).transition_to!(done.id) }) do
        LockOrder.each_card(Card.where(id: [*staying, leaving]), at: [todo]) { seen << it }
      end
    end

    assert_equal staying.map(&:id).sort, seen.map(&:id).sort
    assert_equal seen.map(&:id).sort, seen.map(&:id)
  end
end
