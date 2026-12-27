# frozen_string_literal: true

require 'test_helper'

class ProjectsControllerTest < ActionDispatch::IntegrationTest
  setup do
    sign_in_as(users(:one))
    @project = Project.create!(name: 'Roadrunner', organisation: organisations(:acme))
  end

  test 'offers a free code, gives one to a project left without, and says when one is taken' do
    acme = organisations(:acme)
    get suggested_code_organisation_projects_path(acme, name: 'Roads')
    assert_equal ['ROAD2', 'text/plain'], [response.body, response.media_type]
    get suggested_code_organisation_projects_path(organisations(:globex), name: 'Roads')
    assert_response :not_found

    post organisation_projects_path(acme), params: { project: { name: 'Roads', code: '' } }
    roads = Project.find_by!(name: 'Roads')
    assert_equal 'ROAD2', roads.code

    patch organisation_project_path(acme, roads), params: { project: { code: 'road' } }
    assert_response :unprocessable_content
    assert_select '[role=alert] li', count: 1
    assert_equal 'ROAD2', roads.reload.code
  end

  test 'a member who is not an admin is not offered a new project, and is refused one' do
    acme = organisations(:acme)
    form = new_organisation_project_path(acme)
    get organisation_path(acme)
    assert_select 'a[href=?]', form, count: 2

    sign_in_as(users(:two))
    get organisation_path(acme)
    assert_select 'a[href=?]', form, count: 0
    [form, suggested_code_organisation_projects_path(acme, name: 'Roads')].each do |path|
      get path
      assert_response :not_found
    end

    assert_no_difference -> { Project.count } do
      post organisation_projects_path(acme), params: { project: { name: 'Roads', code: '' } }
    end
    assert_redirected_to organisation_path(acme)
    assert_equal I18n.t('commands.refused.create_project_needs_admin'), flash[:alert]

    # Their own organisation is theirs to add to.
    get new_organisation_project_path(users(:two).personal_organisation)
    assert_response :success
  end

  test 'show ignores a filter naming another place, and opens the board at each status' do
    acme = organisations(:acme)
    card = Card.create!(title: 'In the project', type: :feature, creator: users(:one),
                        organisation: acme, project: @project)
    other = Project.create!(name: 'Other', organisation: acme)

    get organisation_project_path(acme, @project, project_id: other.id)

    assert_select 'main li', text: /In the project/
    assert_select 'nav[data-card-views] a[href*=?]', "project_id=#{other.id}", count: 0
    column = cards_path(project_id: @project.id, workflow_id: card.workflow.id,
                        anchor: "column-#{card.status.id}")
    assert_select '#place-summary li a[href=?] strong', column, text: '1'
  end

  test 'show lists open cards under the same views as home, scoped to the project' do
    here  = Card.create!(title: 'In the project', type: :feature, creator: users(:one),
                         assignee: users(:one), organisation: organisations(:acme),
                         project: @project)
    other = Card.create!(title: 'Org but no project', type: :feature, creator: users(:one),
                         assignee: users(:one), organisation: organisations(:acme))

    get organisation_project_path(organisations(:acme), @project)

    assert_response :success
    assert_match here.title, response.body
    assert_no_match(/#{Regexp.escape(other.title)}/, response.body)
    # Views link back to this project rather than the home dashboard.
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

  test 'show triage tab leaves out closed cards, as the board does' do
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
  test 'settings render the confirm-to-delete form' do
    get settings_organisation_project_path(organisations(:acme), @project, 'delete')

    assert_response :success
    assert_select 'main nav a[aria-current=page]', text: 'Delete project'
    assert_match 'confirm-delete', response.body
    assert_match @project.name, response.body
  end

  test 'a member who is not an admin has no project settings, and is refused every change' do
    acme = organisations(:acme)
    settings = edit_organisation_project_path(acme, @project)
    get organisation_project_path(acme, @project)
    assert_select 'a[href=?]', settings, count: 2

    sign_in_as(users(:two))
    get organisation_project_path(acme, @project)
    assert_select 'a[href=?]', settings, count: 0
    [settings, settings_organisation_project_path(acme, @project, 'delete')].each do |path|
      get path
      assert_response :not_found
    end

    patch organisation_project_path(acme, @project), params: { project: { name: 'X', code: 'X' } }
    assert_redirected_to organisation_project_path(acme, @project)
    assert_equal I18n.t('commands.refused.not_project_admin'), flash[:alert]
    assert_equal 'Roadrunner', @project.reload.name

    delete organisation_project_path(acme, @project)
    assert_redirected_to organisation_project_path(acme, @project)
    assert_equal I18n.t('commands.refused.delete_project_needs_admin'), flash[:alert]
  end

  test 'destroy deletes the project through its command, detaching its cards' do
    card = Card.create!(title: 'Kept', type: :feature, creator: users(:one),
                        organisation: organisations(:acme), project: @project)

    delete organisation_project_path(organisations(:acme), @project)

    assert_redirected_to organisation_path(organisations(:acme))
    assert_equal I18n.t('flash.projects.destroy.notice'), flash[:notice]
    assert_not Project.exists?(@project.id)
    assert_nil card.reload.project
    assert_equal users(:one), card.events.sole.actor
  end
end
