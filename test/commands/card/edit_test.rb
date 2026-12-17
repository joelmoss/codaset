# frozen_string_literal: true

require 'test_helper'

# The card form's edit (ADR 0003): title, type, description and assignee, changing only the
# fields it is given.
class Card::EditTest < ActiveSupport::TestCase
  setup do
    @card = Card.create!(title: 'Card', type: :feature, description: 'Before',
                         creator: users(:one), organisation: organisations(:acme),
                         assignee: users(:one), state: statuses(:acme_plan_doing).id)
  end

  def edit(**) = Card::Edit.call(card: @card, actor: users(:one), **)

  test 'compares only submitted fields against their originals under lock' do
    originals = { title: 'Card', description: 'Before' }
    Card.find(@card.id).update!(description: 'Concurrent')

    assert_predicate edit(title: 'Renamed', originals:), :ok?
    assert_equal :conflict, edit(description: 'Overwrite', originals:).reason
    assert_equal :conflict, edit(type: 'bug', originals:).reason
    assert_equal %w[Renamed Concurrent feature],
                 @card.reload.values_at(:title, :description, :type)
  end

  test 'changes only the fields it is given' do
    Card.find(@card.id).update!(description: 'Somebody else wrote this')

    assert_predicate edit(title: 'Renamed'), :ok?
    @card.reload
    assert_equal 'Renamed', @card.title
    assert_equal 'Somebody else wrote this', @card.description
    assert_predicate @card, :feature?
    assert_equal users(:one), @card.assignee
  end

  test 'changes the type and description' do
    assert_predicate edit(type: 'bug', description: ''), :ok?
    @card.reload
    assert_predicate @card, :bug?
    assert_predicate @card.description, :blank?
  end

  test 'an invalid field is refused, with the error on the card' do
    result = edit(title: '', description: 'Lost')

    assert_equal :invalid, result.reason
    assert @card.errors.added?(:title, :blank)
    assert_equal 'Before', @card.reload.description
  end

  test 'assigns and unassigns, by record or id' do
    assert_predicate edit(assignee: users(:two).id), :ok?
    assert_equal users(:two), @card.reload.assignee

    assert_predicate edit(assignee: nil), :ok?
    assert_nil @card.reload.assignee
  end

  test 'an assignee who is not a member is refused, and nothing else is saved' do
    stranger = User.create!(email_address: 'stranger@example.com')

    result = edit(title: 'Renamed', assignee: stranger)

    assert_equal :not_a_member, result.reason
    assert @card.errors.added?(:assignee, :not_a_member)
    assert_equal 'Card', @card.reload.title
  end

  test 'an assignee id that is not there is refused as not a member' do
    result = edit(assignee: SecureRandom.uuid)

    assert_equal :not_a_member, result.reason
    assert @card.errors.added?(:assignee, :not_a_member)
    assert_equal users(:one), @card.reload.assignee
  end
end
