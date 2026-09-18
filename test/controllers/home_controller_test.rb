# frozen_string_literal: true

require 'test_helper'

class HomeControllerTest < ActionDispatch::IntegrationTest
  setup do
    sign_in_as(users(:one))
  end

  # Both users are members, so a card here can be created by either and assigned to either. Every
  # card has an organisation now, and an assignee has to be a member of it — see Card.
  def acme = organisations(:acme)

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
                   assignee: users(:one))
          .tap { move_card(it, 'dev', 'doing') }
    end

    card.call('Only one')
    one = count_queries { get root_path(tab: 'assigned') }
    assert_response :success

    4.times { |i| card.call("Extra #{i}") }
    many = count_queries { get root_path(tab: 'assigned') }
    assert_response :success

    assert_equal one, many, 'query count grew with the number of cards, so the N+1 is back'
  end

  test 'tab strip shows a per-tab count' do
    Card.create!(title: 'A1', type: :feature, creator: users(:two), organisation: acme,
                 assignee: users(:one))
    Card.create!(title: 'A2', type: :feature, creator: users(:two), organisation: acme,
                 assignee: users(:one))
    Card.create!(title: 'C1', type: :feature, creator: users(:one), organisation: acme,
                 assignee: users(:two))

    get root_path

    assert_response :success
    assert_select 'a[role=tab]', text: /Assigned to me\s*2/
    assert_select 'a[role=tab]', text: /Created by me\s*1/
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
                 project: project)

    get root_path

    assert_response :success
    assert_match organisations(:acme).name, response.body
    assert_match project.name, response.body
  end

  test 'lists only cards assigned to the current user, newest first' do
    mine_old = Card.create!(title: 'Mine old', type: :feature, creator: users(:one),
                            organisation: acme, assignee: users(:one))
    mine_old.update_columns(created_at: 2.minutes.ago, updated_at: 2.minutes.ago) # rubocop:disable Rails/SkipsModelValidations
    mine_new = Card.create!(title: 'Mine new', type: :feature, creator: users(:one),
                            organisation: acme, assignee: users(:one))
    theirs   = Card.create!(title: 'Theirs', type: :feature, creator: users(:two),
                            organisation: acme, assignee: users(:two))
    unassigned = Card.create!(title: 'Unassigned', type: :feature, creator: users(:one))

    get root_path

    assert_response :success
    assert_match mine_new.title, response.body
    assert_match mine_old.title, response.body
    assert_no_match(/#{Regexp.escape(theirs.title)}/, response.body)
    assert_no_match(/#{Regexp.escape(unassigned.title)}/, response.body)
    assert_operator response.body.index(mine_new.title), :<,
                    response.body.index(mine_old.title)
  end

  private

    def count_queries(&)
      count = 0
      counter = ->(*, payload) { count += 1 if !payload[:name].in?(%w[SCHEMA TRANSACTION]) }
      ActiveSupport::Notifications.subscribed(counter, 'sql.active_record', &)
      count
    end
end
