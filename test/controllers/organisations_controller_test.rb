# frozen_string_literal: true

require 'test_helper'

class OrganisationsControllerTest < ActionDispatch::IntegrationTest
  test 'unauthenticated users are sent to sign in' do
    get new_organisation_path

    assert_redirected_to new_session_path
  end

  test 'authenticated users without a membership are redirected to new organisation' do
    user = User.create!(email_address: 'no-org@example.com')
    sign_in_as(user)

    get root_path

    assert_redirected_to new_organisation_path
  end

  test 'authenticated users land on their first organisation' do
    user = users(:one)
    sign_in_as(user)

    get root_path

    assert_redirected_to organisation_path(user.organisations.order(:created_at).first)
  end

  test 'new renders for an authenticated user without a membership' do
    user = User.create!(email_address: 'pending@example.com')
    sign_in_as(user)

    get new_organisation_path

    assert_response :success
  end

  test 'create persists the org, makes the user its first member, and redirects to the org' do
    user = User.create!(email_address: 'founder@example.com')
    sign_in_as(user)

    assert_difference(
      -> { Organisation.count } => 1,
      -> { OrganisationMembership.count } => 1
    ) do
      post organisations_path, params: { organisation: { name: 'Initech' } }
    end

    org = Organisation.order(:created_at).last
    assert_equal('Initech', org.name)
    assert_equal(user, org.creator)
    assert_includes(org.members, user)
    assert_redirected_to(organisation_path(org))
    assert_equal('Organisation created.', flash[:notice])
  end

  test 'create re-renders new on validation failure' do
    user = User.create!(email_address: 'founder2@example.com')
    sign_in_as(user)

    assert_no_difference [-> { Organisation.count }, -> { OrganisationMembership.count }] do
      post organisations_path, params: { organisation: { name: '' } }
    end

    assert_response :unprocessable_entity
  end

  test 'show renders when the org has projects' do
    user = users(:one)
    sign_in_as(user)

    get organisation_path(organisations(:one))

    assert_response :success
  end

  test 'show redirects to new project page when the org has none' do
    user = users(:one)
    empty_org = Organisation.create!(name: 'Empty', creator: user)
    empty_org.organisation_memberships.create!(user: user)
    sign_in_as(user)

    get organisation_path(empty_org)

    assert_redirected_to new_organisation_project_path(empty_org)
  end

  test 'show 404s when the user is not a member' do
    outsider = User.create!(email_address: 'outsider@example.com')
    own_org = Organisation.create!(name: 'Outsider Co', creator: outsider)
    own_org.organisation_memberships.create!(user: outsider)
    sign_in_as(outsider)

    get organisation_path(organisations(:one))

    assert_response :not_found
  end
end
