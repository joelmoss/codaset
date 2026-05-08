# frozen_string_literal: true

FixtureKit.define do
  user_one = User.create!(email_address: 'one@example.com')
  user_two = User.create!(email_address: 'two@example.com')

  organisation_one = Organisation.create!(name: 'Acme', creator: user_one)
  organisation_two = Organisation.create!(name: 'Globex', creator: user_two)

  OrganisationMembership.create!(user: user_one, organisation: organisation_one)
  OrganisationMembership.create!(user: user_two, organisation: organisation_one)
  OrganisationMembership.create!(user: user_two, organisation: organisation_two)

  expose(
    user_one: user_one,
    user_two: user_two,
    organisation_one: organisation_one,
    organisation_two: organisation_two
  )
end
