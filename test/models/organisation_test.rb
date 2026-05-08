# frozen_string_literal: true

require 'test_helper'

class OrganisationTest < ActiveSupport::TestCase
  fixture 'default'

  test 'requires a creator' do
    org = Organisation.new(name: 'Initech')
    assert_not(org.valid?)
    assert_includes(org.errors[:creator], 'must exist')
  end

  test 'lists members through memberships' do
    acme = fixture.organisation_one
    assert_includes(acme.members, fixture.user_one)
    assert_includes(acme.members, fixture.user_two)
  end
end
