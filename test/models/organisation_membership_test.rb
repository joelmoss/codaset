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

  test 'whoever creates an organisation joins it as its admin; anyone else joins as a member' do
    organisation = Organisation.create!(name: 'Initech', creator: users(:two))

    creator = organisation.organisation_memberships.create!(user: users(:two))
    member = organisation.organisation_memberships.create!(user: users(:one))

    assert_predicate creator, :admin?
    assert_not_predicate member, :admin?
  end
end
