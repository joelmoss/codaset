# frozen_string_literal: true

require 'test_helper'

class UserTest < ActiveSupport::TestCase
  fixture 'default'

  test 'downcases and strips email_address' do
    user = User.new(email_address: ' DOWNCASED@EXAMPLE.COM ')
    assert_equal('downcased@example.com', user.email_address)
  end

  test 'tracks organisations the user created' do
    assert_includes(fixture.user_one.created_organisations, fixture.organisation_one)
    assert_includes(fixture.user_two.created_organisations, fixture.organisation_two)
  end

  test 'lists organisations through memberships' do
    assert_equal([fixture.organisation_one], fixture.user_one.organisations.to_a)
    assert_equal(
      [fixture.organisation_one, fixture.organisation_two].sort_by(&:id),
      fixture.user_two.organisations.to_a.sort_by(&:id)
    )
  end

  test 'cannot be destroyed while they own organisations' do
    user = fixture.user_one

    assert_no_difference -> { User.count } do
      assert_not(user.destroy)
    end

    assert_not_empty(user.errors[:base])
  end
end
