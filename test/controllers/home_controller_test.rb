# frozen_string_literal: true

require 'test_helper'
require 'test_helpers/query_count_helper'

class HomeControllerTest < ActionDispatch::IntegrationTest
  include QueryCountHelper

  setup do
    sign_in_as(users(:one))
  end

  # Both users are members, so a card here can be created by either and assigned to either. Every
  # card has an organisation now, and an assignee has to be a member of it — see Card.
  def acme = organisations(:acme)

  test 'personal tabs and counts exclude closed cards and former organisations' do
    me = users(:one)
    Card.create!(title: 'Finished', type: :bug, creator: me, assignee: me, closed_at: Time.current)
    Card.create!(title: 'Former team', type: :bug, creator: me, assignee: me, organisation: acme)
    organisation_memberships(:one_acme).delete

    %w[assigned created].each do |tab|
      get root_path(tab:)

      assert_select 'nav[data-card-views] a[aria-current=page]', text: /me\s*0/
      assert_select 'main', text: /Finished|Former team/, count: 0
    end
  end

  test 'created tab lists only cards created by the current user' do
    mine     = Card.create!(title: 'I made this', type: :feature, creator: users(:one),
                            organisation: acme, assignee: users(:two))
    theirs   = Card.create!(title: 'They made this', type: :feature, creator: users(:two),
                            organisation: acme, assignee: users(:one))

    get root_path(tab: 'created')

    assert_response :success
    assert_match mine.title, response.body
    assert_no_match(/#{Regexp.escape(theirs.title)}/, response.body)
  end

  test 'the dashboard costs the same number of queries however many cards it lists' do
    # The N+1 this is guarding: the list renders a state badge per row, and `current_state` fires
    # its own `transitions` lookup unless the relation preloaded one. Asserting the *shape* rather
    # than a fixed number, so an unrelated query added elsewhere does not fail this and a
    # reintroduced per-row query still does.
    card = lambda do |title|
      Card.create!(title:, type: :feature, creator: users(:two), organisation: acme,
                   assignee: users(:one), state: statuses(:acme_plan_doing).id)
    end

    card.call('Only one')
    one = count_queries { get root_path(tab: 'assigned') }
    assert_response :success

    4.times { |i| card.call("Extra #{i}") }
    many = count_queries { get root_path(tab: 'assigned') }
    assert_response :success

    assert_equal one, many, 'query count grew with the number of cards, so the N+1 is back'
  end

  test 'the dashboard shows a count for each view' do
    Card.create!(title: 'A1', type: :feature, creator: users(:two), organisation: acme,
                 assignee: users(:one))
    Card.create!(title: 'A2', type: :feature, creator: users(:two), organisation: acme,
                 assignee: users(:one))
    Card.create!(title: 'C1', type: :feature, creator: users(:one), organisation: acme,
                 assignee: users(:two))

    get root_path

    assert_response :success
    assert_select 'nav[data-card-views] a', text: /Assigned to me\s*2/
    assert_select 'nav[data-card-views] a', text: /Created by me\s*1/
  end

  test 'unknown tab falls back to assigned' do
    mine = Card.create!(title: 'Assigned to me', type: :feature, creator: users(:one),
                        assignee: users(:one))

    get root_path(tab: 'bogus')

    assert_response :success
    assert_match mine.title, response.body
  end

  test 'card list surfaces organisation and project when no scope is selected' do
    project = Project.create!(name: 'Roadrunner', organisation: organisations(:acme))
    Card.create!(title: 'Has org and project', type: :feature, creator: users(:one),
                 assignee: users(:one), organisation: organisations(:acme),
                 project:)

    get root_path

    assert_response :success
    assert_match organisations(:acme).name, response.body
    assert_match project.name, response.body
  end

  test 'lists only cards assigned to the current user, most recent activity first' do
    mine_old = Card.create!(title: 'Mine old', type: :feature, creator: users(:one),
                            organisation: acme, assignee: users(:one))
    mine_new = Card.create!(title: 'Mine new', type: :feature, creator: users(:one),
                            organisation: acme, assignee: users(:one))
    theirs   = Card.create!(title: 'Theirs', type: :feature, creator: users(:two),
                            organisation: acme, assignee: users(:two))
    unassigned = Card.create!(title: 'Unassigned', type: :feature, creator: users(:one))
    travel 1.minute do
      Card::AddComment.call(card: mine_old, actor: users(:two), body: 'A question')
    end

    get root_path

    assert_response :success
    assert_match mine_new.title, response.body
    assert_match mine_old.title, response.body
    assert_no_match(/#{Regexp.escape(theirs.title)}/, response.body)
    assert_no_match(/#{Regexp.escape(unassigned.title)}/, response.body)
    assert_operator response.body.index(mine_old.title), :<,
                    response.body.index(mine_new.title)
  end

  # Results stay filtered by the old id (visible_to keeps them empty), so the select must say so
  # rather than claim "All…".
  test 'a filter on an organisation or project that is gone says so in its select' do
    project = Project.create!(name: 'Onboarding', organisation: acme)
    get root_path(organisation_id: acme.id, project_id: project.id)
    assert_select 'select[name=organisation_id] option[selected]', text: acme.name
    assert_select 'select[name=project_id] option[selected]', text: 'Onboarding'

    project.destroy!
    organisation_memberships(:one_acme).delete
    get root_path(organisation_id: acme.id, project_id: project.id)

    assert_select "select[name=organisation_id] option[selected][value='']",
                  text: 'No longer available'
    assert_select "select[name=project_id] option[selected][value='']", text: 'No longer available'
    assert_select "option[value='#{acme.id}'], option[value='#{project.id}']", count: 0
    assert_select 'select option[selected]', text: /\AAll /, count: 0
    assert_select 'main', text: /selected organisation or project is no longer available/
  end

  test 'dashboard lists show 50 cards a page, with counts over every card' do
    51.times do |i|
      Card.create!(title: "Card #{i}", type: :feature, creator: users(:one), organisation: acme,
                   assignee: users(:one))
    end

    get root_path(tab: 'assigned', q: nil)

    assert_select 'main ul[role=list] > li', count: 50
    assert_select 'main [role=status]', text: /1–50 of 51 cards/
    assert_select 'nav[data-card-views] a[aria-current=page]', text: /me\s*51/
    assert_select 'nav[aria-label="Pages"]' do
      assert_select 'a[rel=next][href*="page=2"]', text: /Next/
      assert_select 'a[rel=prev]', count: 0
      assert_select '[aria-current=page]', text: /Page 1 of 2/
    end
    assert_match 'Card 50', response.body
    assert_no_match(/Card 0</, response.body)

    get root_path(tab: 'assigned', page: 2)

    assert_select 'main ul[role=list] > li', count: 1
    assert_select 'main [role=status]', text: /51–51 of 51 cards/
    assert_match 'Card 0<', response.body
    assert_select 'nav[aria-label="Pages"] a[rel=prev]', text: /Previous/
    assert_select 'nav[aria-label="Pages"] a[rel=next]', count: 0

    # Both layouts should show the same slice, even when the list is grouped.
    filters = { tab: 'assigned', page: 2, q: 'Card', group: 'project', children: 'hidden' }
    get root_path(**filters)
    board = root_path(**filters, layout: 'board')
    assert_select 'nav[aria-label=Layout] a[href=?]', board, text: 'Board'
    get board
    assert_select 'main section li', count: 1, text: /Card 0/
    assert_select 'nav[aria-label=Layout] a[href=?]', root_path(**filters), text: 'List'
  end

  # A page left behind by deletions shows the last one there is; changing the filters starts over.
  test 'a page past the end shows the last page, and filters and views start at the first' do
    3.times do |i|
      Card.create!(title: "Card #{i}", type: :feature, creator: users(:one), organisation: acme,
                   assignee: users(:one))
    end

    get root_path(tab: 'assigned', page: 9)

    assert_select 'main ul[role=list] > li', count: 3
    assert_select 'nav[aria-label="Pages"]', count: 0
    assert_select 'nav[data-card-views] a[href*="page="]', count: 0
    assert_select 'form input[name=page]', count: 0
  end
end
