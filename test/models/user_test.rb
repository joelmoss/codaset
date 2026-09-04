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

  test 'lists organisations through memberships' do
    assert_equal([organisations(:acme)], users(:one).organisations.to_a)
    assert_equal(
      [organisations(:acme), organisations(:globex)].sort_by(&:id),
      users(:two).organisations.to_a.sort_by(&:id)
    )
  end

  test 'cannot be destroyed while they own organisations' do
    user = users(:one)

    assert_no_difference -> { User.count } do
      assert_not(user.destroy)
    end

    assert_not_empty(user.errors[:base])
  end
end
