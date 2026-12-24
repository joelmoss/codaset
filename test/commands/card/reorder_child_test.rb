# frozen_string_literal: true

require 'test_helper'

class Card::ReorderChildTest < ActiveSupport::TestCase
  setup do
    @parent = card('Improve booking')
    @one, @two, @three = %w[One Two Three].map do |title|
      card(title).tap { Card::SetParent.call(card: it, actor: users(:one), parent: @parent) }
    end
  end

  def card(title)
    Card.create!(title:, type: :feature, creator: users(:one), organisation: organisations(:acme))
  end

  def reorder(child, **anchors)
    Card::ReorderChild.call(card: Card.find(@parent.id), actor: users(:one), child_id: child.id,
                            **anchors.transform_values(&:id))
  end

  def order = @parent.children.in_child_order.pluck(:title)

  test 'places a child before or after another, numbering them all from one' do
    assert_predicate reorder(@three, before: @one), :ok?
    assert_equal %w[Three One Two], order

    assert_predicate reorder(@three, after: @two), :ok?
    assert_equal %w[One Two Three], order
    assert_equal [1, 2, 3], @parent.children.in_child_order.pluck(:child_position)
  end

  test 'changes nothing else about any child, and records nothing' do
    before = @parent.children.order(:id).map { it.attributes.except('child_position') }

    assert_no_difference('CardEvent.count') { reorder(@three, before: @one) }

    assert_equal(before,
                 @parent.children.reload.order(:id).map { it.attributes.except('child_position') })
  end

  test 'moving a child on a board leaves the order of children alone' do
    Card::Move.call(card: @three, actor: users(:one), to: @three.status, before: @one.id)

    assert_equal @three, Card.where(id: [@one, @three]).in_board_order.first
    assert_equal %w[One Two Three], order
  end

  test 'a neighbour that has gone, and a card that is not a child, are refused' do
    Card::SetParent.call(card: @one, actor: users(:one), parent: nil)

    assert_equal :anchor_moved, reorder(@three, before: @one).reason
    assert_equal :child_gone, reorder(@one, before: @two).reason
    assert_equal :cannot_move_further, reorder(@three).reason
    assert_equal %w[Two Three], order
  end

  test 'the page of the parent is signalled' do
    stream = Sync::Streams.for_children(@parent.id)
    before = Sync::Stream.head([stream])
    reorder(@three, before: @one)

    assert_not_equal before, Sync::Stream.head([stream])
  end
end
