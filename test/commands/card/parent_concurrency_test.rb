# frozen_string_literal: true

require 'test_helper'

# Two real connections changing one family at once. Each command locks every card it touches, so
# the second waits, then judges the family as the first left it.
class Card::ParentConcurrencyTest < ActiveSupport::TestCase
  self.use_transactional_tests = false

  setup do
    @cards = %w[Top Middle Bottom].map do |title|
      Card.create!(title:, type: :feature, creator: users(:one), organisation: organisations(:acme))
    end
  end

  teardown { Card.where(id: @cards).find_each(&:destroy!) }

  # Runs both at once, each on its own connection and its own copies of the cards.
  def race(*commands)
    ready = Concurrent::CyclicBarrier.new(commands.size)
    commands.map do |command|
      Thread.new do
        ApplicationRecord.connection_pool.with_connection do
          cards = @cards.map { Card.find(it.id) }
          ready.wait
          command.call(*cards)
        end
      end
    end.map(&:value)
  end

  def link(child, parent) = Card::SetParent.call(card: child, actor: users(:one), parent:)

  test 'a third level cannot be built from both ends at once' do
    10.times do
      results = race(->(top, middle, _) { link(middle, top) },
                     ->(_, middle, bottom) { link(bottom, middle) })

      assert_equal 1, results.count(&:ok?)
      assert_equal 1, Card.where(id: @cards).where.not(parent_id: nil).count
      Card.where(id: @cards).find_each { link(it, nil) }
    end
  end

  test 'of two callers claiming the same child at once, one succeeds' do
    parent, child, = @cards
    link(child, parent)
    status = child.reload.status
    eligible = [{ workflow_id: status.workflow_id, status_ids: [status.id], start_status_id: nil }]
    claims = [users(:one), users(:two)].map do |actor|
      ->(top, *) { Card::ClaimNextChild.call(card: top, actor:, child_id: child.id, eligible:) }
    end
    10.times do
      assert_equal [:next_child_changed], race(*claims).filter_map(&:reason)
      assert_equal 1, CardEvent.where(card: child, action: 'assign').count
      CardEvent.where(card: child, action: 'assign').delete_all
      child.reload.update!(assignee: nil)
    end
  end

  test 'two blockers added at once, with no card in common, cannot close a loop' do
    @cards << Card.create!(title: 'Fourth', type: :feature, creator: users(:one),
                           organisation: organisations(:acme))
    block = lambda do |blocked, blocker|
      Card::AddBlocker.call(card: blocked, actor: users(:one), blocker:)
    end
    a, b, c, d = @cards
    10.times do
      block.call(b, a)
      block.call(d, c)
      results = race(->(_, second, third, _) { block.call(third, second) },
                     ->(first, _, _, fourth) { block.call(first, fourth) })

      assert_equal [:dependency_loop], results.filter_map(&:reason)
      CardDependency.where(blocked: @cards).delete_all
    end
  end

  test 'a related link added from both ends at once is one link' do
    relate = ->(card, related) { Card::AddRelated.call(card:, actor: users(:one), related:) }
    10.times do
      results = race(->(a, b, _) { relate.call(a, b) }, ->(a, b, _) { relate.call(b, a) })

      assert_equal [:already_related], results.filter_map(&:reason)
      assert_equal 1, CardRelation.of(@cards.first.id).count
      CardRelation.of(@cards.first.id).delete_all
    end
  end

  test 'two parents set at once leave one, and one refusal, when both saw none' do
    set = lambda do |child, parent|
      Card::SetParent.call(card: child, actor: users(:one), parent:, original_parent_id: nil)
    end
    results = race(->(top, middle, _) { set.call(middle, top) },
                   ->(_, middle, bottom) { set.call(middle, bottom) })

    assert_equal [:parent_changed], results.filter_map(&:reason)
    child = @cards.second.reload
    assert_equal [child], child.parent.children.to_a
    assert_equal 1, child.events.where(action: 'set_parent').count
  end

  test 'deleting a parent while a child is moved away neither deadlocks nor loses the child' do
    top, middle, bottom = @cards
    assert_predicate link(middle, top), :ok?

    results = race(
      lambda { |t, _, _|
        Card::Destroy.call(card: t, actor: users(:one), title_digest: Card::Destroy.title_digest(t),
                           children_digest: Card::Destroy.children_digest(t))
      },
      ->(_, m, b) { link(m, b) }
    )

    # Whichever went second either saw the family as the first left it, or was refused.
    deleted, moved = results
    assert_includes results.map(&:ok?), true
    assert_equal deleted.refused?, Card.exists?(top.id)
    left_with = moved.ok? ? bottom : nil
    left_with ||= top if deleted.refused?
    assert_equal [left_with&.id], [middle.reload.parent_id]
  end

  test 'two people reordering at once leave one complete order' do
    parent, *children = @cards
    children << Card.create!(title: 'Fourth', type: :feature, creator: users(:one),
                             organisation: organisations(:acme))
    @cards += children.last(1)
    children.each { assert_predicate link(it, parent), :ok? }
    ids = children.map(&:id)

    10.times do
      results = race(
        ->(card, *) { reorder(card, ids[0], after: ids[2]) },
        ->(card, *) { reorder(card, ids[2], before: ids[1]) }
      )

      assert_equal [true, true], results.map(&:ok?)
      ordered = parent.children.in_child_order.pluck(:id, :child_position)
      assert_equal ids.sort, ordered.map(&:first).sort
      assert_equal [1, 2, 3], ordered.map(&:last)
    end
  end

  def reorder(card, child_id, **anchor)
    Card::ReorderChild.call(card:, actor: users(:one), child_id:, **anchor)
  end
end
