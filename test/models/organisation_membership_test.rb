# frozen_string_literal: true

require 'test_helper'

class OrganisationMembershipTest < ActiveSupport::TestCase
  test 'a user cannot join the same organisation twice' do
    duplicate = OrganisationMembership.new(
      user: users(:one),
      organisation: organisations(:acme)
    )
    assert_not(duplicate.valid?)
    assert_includes(duplicate.errors[:user_id], 'has already been taken')
  end
end
