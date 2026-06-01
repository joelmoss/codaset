# frozen_string_literal: true

require 'test_helper'

class ProjectsControllerTest < ActionDispatch::IntegrationTest
  fixture 'default'

  setup do
    sign_in_as(fixture.user_one)
    @project = Project.create!(name: 'Roadrunner', organisation: fixture.organisation_one)
  end

  test 'show lists cards under the same tabs as home, scoped to the project' do
    here  = Card.create!(title: 'In the project', type: :feature, creator: fixture.user_one,
                         assignee: fixture.user_one, organisation: fixture.organisation_one,
                         project: @project)
    other = Card.create!(title: 'Org but no project', type: :feature, creator: fixture.user_one,
                         assignee: fixture.user_one, organisation: fixture.organisation_one)

    get organisation_project_path(fixture.organisation_one, @project)

    assert_response :success
    assert_match here.title, response.body
    assert_no_match(/#{Regexp.escape(other.title)}/, response.body)
    # Tabs link back to this project rather than the home dashboard.
    assert_match organisation_project_path(fixture.organisation_one, @project, tab: 'triage'),
                 response.body
  end

  test 'show triage tab scopes triage cards to the project' do
    here  = Card.create!(title: 'Project triage', type: :feature, creator: fixture.user_one,
                         organisation: fixture.organisation_one, project: @project)
    other = Card.create!(title: 'Project-less triage', type: :feature, creator: fixture.user_one,
                         organisation: fixture.organisation_one)

    get organisation_project_path(fixture.organisation_one, @project, tab: 'triage')

    assert_response :success
    assert_match here.title, response.body
    assert_no_match(/#{Regexp.escape(other.title)}/, response.body)
  end
end
