# frozen_string_literal: true

require 'test_helper'

# Taking back a change of parent. The rules of a link are Card::SetParent's.
class Card::UndoParentTest < ActiveSupport::TestCase
  setup do
    @parent = card('Improve booking')
    @other = card('Improve checkout')
    @one, @two, @three = %w[One Two Three].map { |title| card(title).tap { link(it, @parent) } }
  end

  def card(title)
    Card.create!(title:, type: :feature, creator: users(:one), organisation: organisations(:acme))
  end

  def link(card, parent, actor: users(:one))
    Card::SetParent.call(card: Card.find(card.id), actor:, parent:).value
  end

  def undo(card, token, actor: users(:one))
    Card::Undo.call(card: Card.find(card.id), actor:, **token.to_h)
  end

  def order(parent = @parent) = parent.children.in_child_order.pluck(:title)

  test 'undoes a set, a change and a removal, going back to the former place' do
    added = link(@other, @parent)
    assert_predicate undo(@other, added), :ok?
    assert_nil @other.reload.parent_id

    changed = link(@two, @other)
    assert_predicate undo(@two, changed), :ok?
    assert_equal [%w[One Two Three], []], [order, order(@other)]

    removed = link(@one, nil)
    assert_predicate undo(@one, removed), :ok?
    assert_equal %w[One Two Three], order
  end

  test 'takes the nearest place left when the children beside it have changed' do
    removed = link(@two, nil)
    link(@one, nil)
    link(@one, @parent)
    assert_equal %w[Three One], order
    undo(@two, removed)
    assert_equal %w[Three One Two], order

    removed = link(@one, nil)
    link(@three, nil)
    undo(@one, removed)
    assert_equal %w[One Two], order

    removed = link(@one, nil)
    link(@two, nil)
    link(@three, @parent)
    undo(@one, removed)
    assert_equal %w[One Three], order
  end

  test 'goes back between the children left when both beside it have gone' do
    four, five = %w[Four Five].map { |title| card(title).tap { link(it, @parent) } }
    removed = link(@three, nil)
    [@two, four].each { link(it, nil) }

    undo(@three, removed)
    assert_equal %w[One Three Five], order
    assert_equal five.id, @parent.children.in_child_order.last.id
  end

  test 'is refused once the parent has changed again, even back to the same one' do
    token = link(@two, @other)
    link(@two, nil)
    assert_equal :undo_link_changed, undo(@two, token).reason
    link(@two, @other)
    assert_equal :undo_link_changed, undo(@two, token).reason
    assert_equal @other.id, @two.reload.parent_id
    assert_equal :undo_link_changed, undo(@two, Card::UndoToken.new(action: 'parent')).reason
  end

  test 'runs once' do
    token = link(@two, @other)

    assert_predicate undo(@two, token), :ok?
    assert_equal :undo_link_changed, undo(@two, token).reason
  end

  test 'is refused when either parent has been deleted, which it never brings back' do
    token = link(@two, @other)
    destroy(@other)
    assert_equal :undo_link_changed, undo(@two, token).reason

    token = link(@one, nil)
    destroy(@parent)
    assert_equal :undo_parent_gone, undo(@one, token).reason
    assert_nil @one.reload.parent_id
  end

  def destroy(card)
    result = Card::Destroy.call(card: Card.find(card.id), actor: users(:one),
                                title_digest: Card::Destroy.title_digest(card),
                                children_digest: Card::Destroy.children_digest(card))
    assert_predicate result, :ok?
  end

  test 'is refused when the link would break a rule now, or the person has lost access' do
    token = link(@one, nil)
    link(@two, nil)
    link(@three, nil)
    link(@parent, @other)
    assert_equal :parent_is_a_child, undo(@one, token).reason

    token = link(@two, @other)
    organisation_memberships(:one_acme).delete
    assert_equal :not_visible, undo(@two, token, actor: User.find(users(:one).id)).reason
    assert_equal @other.id, @two.reload.parent_id
  end

  test 'a move, edit, assignment or comment since does not stop it, nor it the undo of a move' do
    moved = Card::Move.call(card: Card.find(@two.id), actor: users(:one),
                            to: statuses(:acme_plan_todo)).value
    token = link(@two, @other)
    Card::Edit.call(card: Card.find(@two.id), actor: users(:one), title: 'Renamed',
                    assignee: users(:one))
    Card::AddComment.call(card: Card.find(@two.id), actor: users(:one), body: 'Hello')

    assert_predicate undo(@two, token), :ok?
    assert_predicate undo(@two, moved), :ok?

    token = link(@two, @other)
    Card::Move.call(card: Card.find(@two.id), actor: users(:one), to: statuses(:acme_plan_doing))
    assert_predicate undo(@two, token), :ok?
  end

  test 'keeps the history and adds an entry marked as an undo to every card it touches' do
    token = link(@two, @other)
    undo(@two, token)

    { @two => 'set_parent', @parent => 'add_child',
      @other => 'remove_child' }.each do |card, action|
      event = card.events.oldest_first.last
      assert_equal [action, true], [event.action, event.undo?]
    end
    assert_equal 3, @two.events.where(action: 'set_parent').count
  end
end
