# frozen_string_literal: true

require 'test_helper'

class ProjectsControllerTest < ActionDispatch::IntegrationTest
  setup do
    sign_in_as(users(:one))
    @project = Project.create!(name: 'Roadrunner', organisation: organisations(:acme))
  end

  test 'show lists cards under the same tabs as home, scoped to the project' do
    here  = Card.create!(title: 'In the project', type: :feature, creator: users(:one),
                         assignee: users(:one), organisation: organisations(:acme),
                         project: @project)
    other = Card.create!(title: 'Org but no project', type: :feature, creator: users(:one),
                         assignee: users(:one), organisation: organisations(:acme))

    get organisation_project_path(organisations(:acme), @project)

    assert_response :success
    assert_match here.title, response.body
    assert_no_match(/#{Regexp.escape(other.title)}/, response.body)
    # Tabs link back to this project rather than the home dashboard.
    assert_match organisation_project_path(organisations(:acme), @project, tab: 'triage'),
                 response.body
  end

  test 'show triage tab scopes triage cards to the project' do
    here  = Card.create!(title: 'Project triage', type: :feature, creator: users(:one),
                         organisation: organisations(:acme), project: @project)
    other = Card.create!(title: 'Project-less triage', type: :feature, creator: users(:one),
                         organisation: organisations(:acme))

    get organisation_project_path(organisations(:acme), @project, tab: 'triage')

    assert_response :success
    assert_match here.title, response.body
    assert_no_match(/#{Regexp.escape(other.title)}/, response.body)
  end

  test 'show triage tab leaves out closed cards, as the board and Overview do' do
    open = Card.create!(title: 'Open triage', type: :feature, creator: users(:one),
                        organisation: organisations(:acme), project: @project)
    closed = Card.create!(title: 'Closed triage', type: :feature, creator: users(:one),
                          organisation: organisations(:acme), project: @project)
    result = Card::Close.call(card: closed, outcome: closed.workflow.outcomes.active.first,
                              actor: users(:one))
    assert_predicate result, :ok?

    get organisation_project_path(organisations(:acme), @project, tab: 'triage')

    assert_match open.title, response.body
    assert_no_match(/#{Regexp.escape(closed.title)}/, response.body)
  end

  # This page renders ConfirmDelete and had no test behind it, so a render error reached the
  # browser before anything else noticed. Organisations already covered its own edit render;
  # projects did not, and now do.
  test 'edit renders the confirm-to-delete form' do
    get edit_organisation_project_path(organisations(:acme), @project)

    assert_response :success
    assert_match 'confirm-delete', response.body
    assert_match @project.name, response.body
  end
end
