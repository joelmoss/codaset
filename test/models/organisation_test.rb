# frozen_string_literal: true

require 'test_helper'

class OrganisationTest < ActiveSupport::TestCase
  test 'requires a creator' do
    org = Organisation.new(name: 'Initech')
    assert_not(org.valid?)
    assert_includes(org.errors[:creator], 'must exist')
  end

  test 'lists members through memberships' do
    acme = organisations(:acme)
    assert_includes(acme.members, users(:one))
    assert_includes(acme.members, users(:two))
  end
end
