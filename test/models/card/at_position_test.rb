# frozen_string_literal: true

require 'test_helper'

# `Card.at` — the one place the `transitions.most_recent` join lives. Exercised directly rather
# than through a board request, so a change to the join shape fails here first.
class Card::AtPositionTest < ActiveSupport::TestCase
  def dev = pipelines(:system_dev)
  def plan = pipelines(:system_plan)

  def card(**attrs)
    Card.create!({ title: 'A card', type: :bug, creator: users(:one) }.merge(attrs))
  end

  def card_at(pipeline, lane)
    card.tap { it.update!(pipeline_id: pipeline.id, state: lane) }
  end

  test 'finds the cards in one lane of one pipeline' do
    here = card_at(dev, 'doing')
    card_at(dev, 'todo')
    card_at(plan, 'doing')

    assert_equal [here], Card.at(Card::Position.new(pipeline: dev, lane: 'doing')).to_a
  end

  # The board reads a column total off the relation once the page is full, so a custom SELECT here
  # would break it — `.count` cannot be done in SQL on one.
  test 'the relation can be counted' do
    2.times { card_at(dev, 'doing') }

    assert_equal 2, Card.at(Card::Position.new(pipeline: dev, lane: 'doing')).count
  end

  # The board fetches a page of one column and counts the rest off the same relation, so ordering
  # and limiting have to compose with this. The controller test asserts the rendered order; this
  # asserts the query underneath it.
  test 'the relation takes board order and a limit' do
    position = Card::Position.new(pipeline: dev, lane: 'doing')
    3.times { card_at(dev, 'doing') }

    ordered = Card.at(position).in_board_order.to_a
    assert_equal 3, ordered.size
    assert_equal Card.at(position).in_board_order.limit(2).to_a, ordered.first(2)
  end

  test 'the relation composes with other scopes' do
    mine = card_at(dev, 'doing')
    position = Card::Position.new(pipeline: dev, lane: 'doing')

    assert_equal [mine], Card.at(position).visible_to(users(:one)).to_a
    assert_empty Card.at(position).visible_to(users(:two)).to_a
  end

  # Both shapes of triage, which is the whole reason this is one scope rather than two. A card that
  # has never transitioned has no row to match at all; a card sent back has a row naming no
  # pipeline. A caller asking for triage should not have to know which it is dealing with.
  test 'triage finds a card that has never moved' do
    never_moved = card

    assert_includes Card.at(Card::Position.triage), never_moved
  end

  test 'triage finds a card that moved back' do
    returned = card_at(dev, 'doing')
    returned.update!(pipeline_id: nil, state: 'triage')

    assert_includes Card.at(Card::Position.triage), returned
  end

  test 'triage excludes a card sitting in a pipeline' do
    assert_not_includes Card.at(Card::Position.triage), card_at(dev, 'doing')
  end

  # Superseded rows are marked most_recent: NULL, so a join matching [true, nil] would return the
  # card once per historic state. See Transition.most_recent.
  test 'a card that moved through a lane is not still found in it' do
    moved = card_at(dev, 'todo')
    moved.update!(pipeline_id: dev.id, state: 'doing')

    assert_empty Card.at(Card::Position.new(pipeline: dev, lane: 'todo')).to_a
    assert_equal [moved], Card.at(Card::Position.new(pipeline: dev, lane: 'doing')).to_a
  end

  test 'a card is found once, not once per transition it has made' do
    busy = card_at(dev, 'todo')
    busy.update!(pipeline_id: dev.id, state: 'doing')
    busy.update!(pipeline_id: dev.id, state: 'todo')

    assert_equal [busy], Card.at(Card::Position.new(pipeline: dev, lane: 'todo')).to_a
  end

  test 'selecting_current_state folds the lane in without a second query' do
    card_at(dev, 'doing')
    found = Card.at(Card::Position.new(pipeline: dev, lane: 'doing')).selecting_current_state.first

    assert found.has_attribute?(Card::CURRENT_STATE_ALIAS)
    assert_queries_count(0) { assert_equal 'doing', found.current_state }
  end
end
