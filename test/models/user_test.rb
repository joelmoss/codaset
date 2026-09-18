# frozen_string_literal: true

require 'test_helper'

class UserTest < ActiveSupport::TestCase
  test 'downcases and strips email_address' do
    user = User.new(email_address: ' DOWNCASED@EXAMPLE.COM ')
    assert_equal('downcased@example.com', user.email_address)
  end

  test 'tracks organisations the user created' do
    assert_includes(users(:one).created_organisations, organisations(:acme))
    assert_includes(users(:two).created_organisations, organisations(:globex))
  end

  test 'lists organisations through memberships, personal included' do
    assert_equal(
      [organisations(:acme), organisations(:personal_one)].sort_by(&:id),
      users(:one).organisations.to_a.sort_by(&:id)
    )
    assert_equal(
      [organisations(:acme), organisations(:globex), organisations(:personal_two)].sort_by(&:id),
      users(:two).organisations.to_a.sort_by(&:id)
    )
  end

  test 'a new user is created with their own personal organisation, and is its only member' do
    user = User.create!(email_address: 'fresh@example.com')
    personal = user.personal_organisation

    assert_predicate personal, :personal?
    assert_equal Organisation::PERSONAL_NAME, personal.name
    assert_equal [user], personal.members.to_a
  end

  test 'cannot be destroyed while they own organisations' do
    user = users(:one)

    assert_no_difference -> { User.count } do
      assert_not(user.destroy)
    end

    assert_not_empty(user.errors[:base])
  end
end
