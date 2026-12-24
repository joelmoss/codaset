# frozen_string_literal: true

require 'test_helper'

class Card::SetParentTest < ActiveSupport::TestCase
  setup do
    @parent = card('Improve booking')
    @child = card('Booking form')
  end

  def card(title, **)
    Card.create!(title:, type: :feature, creator: users(:one), organisation: organisations(:acme),
                 **)
  end

  def link(child, parent, actor: users(:one), **)
    Card::SetParent.call(card: child, actor:, parent:, **)
  end

  def link!(child, parent) = assert_predicate(link(child, parent), :ok?)

  def events(card) = card.events.oldest_first.pluck(:action)

  test 'new children go last, across projects and workflows, and nothing else about them changes' do
    other = Project.create!(name: 'Mag', organisation: organisations(:acme),
                            default_workflow: workflows(:acme_editorial))
    second = card('Date picker', project: other, assignee: users(:two))
    before = second.reload.attributes.except('parent_id', 'child_position', 'updated_at',
                                             'activity_at')
    status = second.status

    link!(@child, @parent)
    link!(second, @parent)

    assert_equal [@child, second], @parent.children.in_child_order.to_a
    assert_equal before, second.reload.attributes.slice(*before.keys)
    assert_equal status, second.status
  end

  test 'a change of parent is recorded on the child and on both parents, by title' do
    link!(@child, @parent)
    next_parent = card('Rework booking')
    link!(@child, next_parent)
    link!(@child, nil)

    assert_equal %w[set_parent set_parent remove_parent], events(@child)
    assert_equal %w[add_child remove_child], events(@parent)
    assert_equal %w[add_child remove_child], events(next_parent)
    moved = @child.events.oldest_first.second.details
    assert_equal ['Rework booking', 'Improve booking'],
                 moved.values_at('other_card_title', 'former_parent_title')
  end

  test 'setting the parent it already has records nothing' do
    link!(@child, @parent)
    assert_no_difference('CardEvent.count') { link!(@child, @parent) }
  end

  test 'a card is never its own parent, and there is no third level from either end' do
    link!(@child, @parent)
    outsider = card('Outsider')

    assert_equal :parent_is_itself, link(outsider, outsider).reason
    assert_equal :parent_is_a_child, link(outsider, @child).reason
    assert_equal :parent_has_children, link(@parent, outsider).reason
    assert_nil outsider.reload.parent_id
    assert_nil @parent.reload.parent_id
  end

  test 'a parent in another organisation is refused, and one the actor cannot see is not named' do
    foreign = Card.create!(title: 'Secret', type: :bug, creator: users(:two),
                           organisation: organisations(:globex))

    assert_equal :parent_elsewhere, link(@child, foreign, actor: users(:two)).reason
    hidden = link(@child, foreign)
    assert_equal :parent_missing, hidden.reason
    assert_no_match 'Secret', hidden.message
  end

  test 'a parent changed since the caller looked is not replaced' do
    link!(@child, @parent)

    result = link(@child, card('Late'), original_parent_id: nil)

    assert_equal :parent_changed, result.reason
    assert_equal @parent, @child.reload.parent
  end

  test 'a parent deleted after it was read is refused' do
    Card.find(@parent.id).destroy!

    assert_equal :parent_missing, link(@child, @parent).reason
  end

  # A member who has left the organisation is still the assignee, which a full save would refuse.
  test 'an assignee who has left does not stop the link' do
    assigned = card('Assigned', assignee: users(:two))
    OrganisationMembership.where(user: users(:two), organisation: organisations(:acme)).delete_all

    link!(assigned, @parent)
  end

  test 'a link leaves the history number alone, so an Undo of an earlier move survives' do
    @child = card('Placed', state: statuses(:acme_plan_todo).id)
    move = Card::Move.call(card: @child, actor: users(:one), to: statuses(:acme_plan_doing))
    assert_predicate move, :ok?

    link!(@child, @parent)

    undo = Card::Undo.call(card: @child, actor: users(:one), **move.value.to_h)
    assert_predicate undo, :ok?
    assert_equal statuses(:acme_plan_todo), @child.reload.status
  end

  test 'every card a change of parent touches is signalled, and so is a write to the child' do
    link!(@child, @parent)
    next_parent = card('Rework booking')
    streams = [Sync::Streams.for_record(@child.id), Sync::Streams.for_children(@parent.id),
               Sync::Streams.for_children(next_parent.id)]

    before = Sync::Stream.head(streams)
    link!(@child, next_parent)
    changed = Sync::Stream.head(streams)
    streams.each { assert_not_equal before[it], changed[it] }

    Card::Close.call(card: @child, actor: users(:one), outcome: @child.workflow.outcomes.first)
    assert_not_equal changed[streams.last], Sync::Stream.head(streams)[streams.last]
  end

  test 'the cards are locked together, in id order' do
    link!(@child, @parent)
    next_parent = card('Rework booking')

    locks = locks_taken { link!(@child, next_parent) }

    assert_equal([@parent, @child, next_parent].map(&:id).sort,
                 locks.filter_map { |table, id, _| id if table == 'cards' })
  end
end
