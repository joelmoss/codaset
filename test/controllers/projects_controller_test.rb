# frozen_string_literal: true

require 'test_helper'

class ProjectsControllerTest < ActionDispatch::IntegrationTest
  test 'new renders for a member' do
    sign_in_as(users(:one))

    get new_organisation_project_path(organisations(:one))

    assert_response :success
  end

  test 'new 404s for a non-member' do
    outsider = User.create!(email_address: 'outsider@example.com')
    Organisation.create!(name: 'Outside', creator: outsider).then do |org|
      org.organisation_memberships.create!(user: outsider)
    end
    sign_in_as(outsider)

    get new_organisation_project_path(organisations(:one))

    assert_response :not_found
  end

  test 'create persists the project and redirects to it' do
    sign_in_as(users(:one))
    org = organisations(:one)

    assert_difference(-> { org.projects.count }, 1) do
      post organisation_projects_path(org), params: { project: { name: 'Apollo' } }
    end

    project = org.projects.order(:created_at).last
    assert_redirected_to organisation_project_path(org, project)
    assert_equal 'Project created.', flash[:notice]
  end

  test 'show renders for a member' do
    sign_in_as(users(:one))
    org = organisations(:one)
    project = projects(:one)

    get organisation_project_path(org, project)

    assert_response :success
  end

  test 'show 404s for a non-member' do
    outsider = User.create!(email_address: 'outsider@example.com')
    Organisation.create!(name: 'Outside', creator: outsider).then do |org|
      org.organisation_memberships.create!(user: outsider)
    end
    sign_in_as(outsider)

    get organisation_project_path(organisations(:one), projects(:one))

    assert_response :not_found
  end

  test 'create re-renders new on validation failure' do
    sign_in_as(users(:one))
    org = organisations(:one)

    assert_no_difference -> { Project.count } do
      post organisation_projects_path(org), params: { project: { name: '' } }
    end

    assert_response :unprocessable_entity
  end
end
