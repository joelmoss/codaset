# frozen_string_literal: true

require 'test_helper'

class HomeControllerTest < ActionDispatch::IntegrationTest
  fixture 'default'

  setup do
    sign_in_as(fixture.user_one)
  end

  test 'created tab lists only cards created by the current user' do
    mine     = Card.create!(title: 'I made this', type: :feature, creator: fixture.user_one,
                            assignee: fixture.user_two)
    theirs   = Card.create!(title: 'They made this', type: :feature, creator: fixture.user_two,
                            assignee: fixture.user_one)

    get root_path(tab: 'created')

    assert_response :success
    assert_match mine.title, response.body
    assert_no_match(/#{Regexp.escape(theirs.title)}/, response.body)
  end

  test 'tab strip shows a per-tab count' do
    Card.create!(title: 'A1', type: :feature, creator: fixture.user_two,
                 assignee: fixture.user_one)
    Card.create!(title: 'A2', type: :feature, creator: fixture.user_two,
                 assignee: fixture.user_one)
    Card.create!(title: 'C1', type: :feature, creator: fixture.user_one,
                 assignee: fixture.user_two)

    get root_path

    assert_response :success
    assert_select 'a[role=tab]', text: /Assigned to me\s*2/
    assert_select 'a[role=tab]', text: /Created by me\s*1/
  end

  test 'unknown tab falls back to assigned' do
    mine = Card.create!(title: 'Assigned to me', type: :feature, creator: fixture.user_one,
                        assignee: fixture.user_one)

    get root_path(tab: 'bogus')

    assert_response :success
    assert_match mine.title, response.body
  end

  test 'card list surfaces organisation and project when no scope is selected' do
    project = Project.create!(name: 'Roadrunner', organisation: fixture.organisation_one)
    Card.create!(title: 'Has org and project', type: :feature, creator: fixture.user_one,
                 assignee: fixture.user_one, organisation: fixture.organisation_one,
                 project: project)

    get root_path

    assert_response :success
    assert_match fixture.organisation_one.name, response.body
    assert_match project.name, response.body
  end

  test 'lists only cards assigned to the current user, newest first' do
    mine_old = Card.create!(title: 'Mine old', type: :feature, creator: fixture.user_one,
                            assignee: fixture.user_one)
    mine_old.update_columns(created_at: 2.minutes.ago, updated_at: 2.minutes.ago) # rubocop:disable Rails/SkipsModelValidations
    mine_new = Card.create!(title: 'Mine new', type: :feature, creator: fixture.user_one,
                            assignee: fixture.user_one)
    theirs   = Card.create!(title: 'Theirs', type: :feature, creator: fixture.user_two,
                            assignee: fixture.user_two)
    unassigned = Card.create!(title: 'Unassigned', type: :feature, creator: fixture.user_one)

    get root_path

    assert_response :success
    assert_match mine_new.title, response.body
    assert_match mine_old.title, response.body
    assert_no_match(/#{Regexp.escape(theirs.title)}/, response.body)
    assert_no_match(/#{Regexp.escape(unassigned.title)}/, response.body)
    assert_operator response.body.index(mine_new.title), :<,
                    response.body.index(mine_old.title)
  end
end
