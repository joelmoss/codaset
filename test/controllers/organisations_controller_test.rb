# frozen_string_literal: true

require 'test_helper'

class OrganisationsControllerTest < ActionDispatch::IntegrationTest
  setup do
    sign_in_as(users(:one))
  end

  test 'whoever creates an organisation is its admin' do
    post organisations_path, params: { organisation: { name: 'Initech' } }

    assert Organisation.find_by!(name: 'Initech').admin?(users(:one))
  end

  test 'index sums up the open cards of each of your organisations, and no others' do
    acme = organisations(:acme)
    Project.create!(name: 'Roadrunner', organisation: acme)
    Card.create!(title: 'Open', type: :bug, creator: users(:one), organisation: acme,
                 assignee: users(:one))
    Card.create!(title: 'Closed', type: :bug, creator: users(:one), organisation: acme,
                 closed_at: Time.current)
    count = acme.projects.count

    get organisations_path

    row = css_select('main li').find { it.at_css("a[href='#{organisation_path(acme)}']") }
    assert_match(/Acme\s*#{count} projects?.*1 open/, row.text.squish)
    assert row.at_css("[title='#{users(:one).email_address}']")
    assert_select 'main a[href=?]', organisation_path(organisations(:globex)), count: 0
  end

  test 'the list follows every organisation of yours, and refetches itself alone' do
    get organisations_path
    heads = JSON.parse(css_select('main sync-stream').first['heads'])
    assert_equal Sync::Streams.for_user(users(:one)).sort, heads.keys.sort

    get organisations_path(sync_fragment: 1)
    assert_select 'sync-stream li a[href=?]', organisation_path(organisations(:acme))
    assert_select 'h1', count: 0
  end

  test 'an organisation with no projects says so, and offers only its admins the first' do
    empty = member_of('Beta Inc')
    link = "#place-summary a[href='#{new_organisation_project_path(empty)}']"
    get organisation_path(empty)
    assert_select '#place-summary', text: /No projects yet/
    assert_select link

    empty.organisation_memberships.find_by!(user: users(:one)).update!(admin: false)
    get organisation_path(empty)
    assert_select '#place-summary', text: /No projects yet/
    assert_select link, count: 0
  end

  test 'a refused rename keeps the real name in the way back, and says what is wrong' do
    patch organisation_path(organisations(:acme)), params: { organisation: { name: '' } }

    assert_select 'main a[href=?]', organisation_path(organisations(:acme)), text: '← Acme'
    assert_select '#name [role=alert] li'
  end

  test 'only admins may rename an organisation' do
    acme = organisations(:acme)
    sign_in_as(users(:two))
    patch organisation_path(acme), params: { organisation: { name: 'Renamed' } }

    assert_redirected_to edit_organisation_path(acme)
    assert_equal 'Acme', acme.reload.name
    # On to the first section they have, still saying why.
    follow_redirect!
    assert_redirected_to settings_organisation_path(acme, 'members')
    assert_equal I18n.t('commands.refused.not_admin'), flash[:alert]
  end

  test 'only admins may delete an organisation' do
    sign_in_as(users(:two))
    delete organisation_path(organisations(:acme))

    assert_redirected_to edit_organisation_path(organisations(:acme))
    assert_equal I18n.t('commands.refused.delete_needs_admin'), flash[:alert]
    assert Organisation.exists?(organisations(:acme).id)
  end

  test 'each section of the settings is a page, linked from the others' do
    acme = organisations(:acme)
    pages = { 'name' => edit_organisation_path(acme) }
    %w[members workflows delete].each { pages[it] = settings_organisation_path(acme, it) }

    pages.each do |id, path|
      get path
      assert_response :success
      assert_select 'main > section', count: 1
      assert_select "main > section##{id}"
      assert_equal pages.values, css_select('main nav a').pluck('href')
      assert_select 'main nav a[aria-current=page][href=?]', path, count: 1
    end

    get "#{edit_organisation_path(acme)}/bogus"
    assert_response :not_found
  end

  test 'an admin has the switch for who manages workflows' do
    get settings_organisation_path(organisations(:acme), 'workflows')
    assert_select '#workflows button[role=switch][aria-checked=false]'
  end

  # Opening workflows to every member does not let them close them again, or delete anything.
  test 'a member who is not an admin has only the list of members' do
    acme = organisations(:acme)
    acme.update!(members_manage_workflows: true)
    sign_in_as(users(:two))

    get edit_organisation_path(acme)
    assert_redirected_to settings_organisation_path(acme, 'members')
    follow_redirect!
    assert_equal [settings_organisation_path(acme, 'members')],
                 css_select('main nav a').pluck('href')
    %w[workflows delete].each do |section|
      get settings_organisation_path(acme, section)
      assert_response :not_found
    end
  end

  test 'show lists open cards under the same views as home, scoped to the organisation' do
    other_org = member_of('Beta Inc')
    here  = Card.create!(title: 'Acme assigned', type: :feature, creator: users(:one),
                         assignee: users(:one), organisation: organisations(:acme))
    other = Card.create!(title: 'Beta assigned', type: :feature, creator: users(:one),
                         assignee: users(:one), organisation: other_org)

    get organisation_path(organisations(:acme))

    assert_response :success
    assert_match here.title, response.body
    assert_no_match(/#{Regexp.escape(other.title)}/, response.body)
    # Views link back to this org rather than the home dashboard, and don't repeat it as a filter.
    assert_select 'nav[data-card-views] a[href=?]',
                  organisation_path(organisations(:acme), tab: 'triage')
    assert_select 'select[name=organisation_id]', count: 0
  end

  test 'show sums up each project, busiest lately first, and links its cards with none' do
    acme = organisations(:acme)
    quiet = Project.create!(name: 'Quiet', organisation: acme)
    busy = Project.create!(name: 'Roadrunner', organisation: acme)
    2.times do |i|
      Card.create!(title: "Open #{i}", type: :bug, creator: users(:one), organisation: acme,
                   project: busy)
    end
    Card.create!(title: 'Closed', type: :bug, creator: users(:one), organisation: acme,
                 project: busy, closed_at: Time.current)
    Card.create!(title: 'Unfiled', type: :bug, creator: users(:one), organisation: acme)

    get organisation_path(acme)

    rows = css_select('#place-summary li').map { it.text.squish }
    paths = css_select('#place-summary li a').pluck('href')
    assert_operator paths.index(organisation_project_path(acme, busy)), :<,
                    paths.index(organisation_project_path(acme, quiet))
    assert_match(/Roadrunner.*2 open/, rows.find { it.include?('Roadrunner') })
    assert_match(/No open cards.*0 open/, rows.find { it.include?('Quiet') })

    get organisation_path(acme, project_id: 'none', tab: 'open')
    assert_select 'main ul[role=list] > li', text: /Unfiled/
    assert_select 'main ul[role=list] > li', text: /Open 0/, count: 0
  end

  test 'show triage tab scopes triage cards to the organisation' do
    other_org = member_of('Beta Inc')
    here  = Card.create!(title: 'Acme triage', type: :feature, creator: users(:one),
                         organisation: organisations(:acme))
    other = Card.create!(title: 'Beta triage', type: :feature, creator: users(:one),
                         organisation: other_org)

    get organisation_path(organisations(:acme), tab: 'triage')

    assert_response :success
    assert_match here.title, response.body
    assert_no_match(/#{Regexp.escape(other.title)}/, response.body)
  end

  test 'edit 404s for organisations the user is not a member of' do
    get edit_organisation_path(organisations(:globex))

    assert_response :not_found
  end

  test 'update renames the organisation and flashes the update notice' do
    patch organisation_path(organisations(:acme)),
          params: { organisation: { name: 'Renamed Co' } }

    assert_redirected_to organisations_path
    assert_equal 'Renamed Co', organisations(:acme).reload.name
    assert_equal I18n.t('flash.organisations.update.notice'), flash[:notice]
  end

  test 'update with a blank name re-renders edit without persisting' do
    patch organisation_path(organisations(:acme)),
          params: { organisation: { name: '' } }

    assert_response :unprocessable_entity
    assert_equal 'Acme', organisations(:acme).reload.name
  end

  test 'destroy deletes the org with its projects, cards, memberships, and flashes the notice' do
    project = Project.create!(name: 'Onboarding', organisation: organisations(:acme))
    card = Card.create!(title: 'Plan onboarding', type: :feature, creator: users(:one),
                        organisation_id: organisations(:acme).id)

    delete organisation_path(organisations(:acme))

    assert_redirected_to organisations_path
    assert_nil Organisation.find_by(id: organisations(:acme).id)
    assert_nil Project.find_by(id: project.id)
    assert_nil Card.find_by(id: card.id)
    assert_empty OrganisationMembership.where(organisation_id: organisations(:acme).id)
    assert_equal I18n.t('flash.organisations.destroy.notice'), flash[:notice]
  end

  test 'destroy 404s for organisations the user is not a member of' do
    delete organisation_path(organisations(:globex))

    assert_response :not_found
    assert Organisation.exists?(organisations(:globex).id)
  end

  # There is nothing to manage: the name is fixed and it cannot be deleted, so the pages that do
  # those things are not reachable for it.
  test 'edit, update and destroy 404 for the personal organisation' do
    personal = organisations(:personal_one)

    get edit_organisation_path(personal)
    assert_response :not_found

    patch organisation_path(personal), params: { organisation: { name: 'Renamed' } }
    assert_response :not_found

    delete organisation_path(personal)
    assert_response :not_found

    assert_equal Organisation::PERSONAL_NAME, personal.reload.name
  end

  test 'show still renders for the personal organisation' do
    get organisation_path(organisations(:personal_one))

    assert_response :success
  end

  private

    # A second organisation the signed-in user belongs to, so cross-org cards clear the tenant
    # guard and the scoping assertions reflect "another org I'm a member of", not a foreign one.
    def member_of(name)
      Organisation.create!(name:, creator: users(:one)).tap do |org|
        OrganisationMembership.create!(user: users(:one), organisation: org)
      end
    end
end
