# frozen_string_literal: true

require 'test_helper'

class Card::DashboardQueryTest < ActiveSupport::TestCase
  test 'presets separate readiness, category and closure across visible work' do
    statuses(:acme_plan_todo).update!(name: 'Ready for Development')
    statuses(:acme_plan_doing).update!(name: 'Ready for Review')
    triage = create_card(:acme_triage, assignee: users(:one))
    waiting = create_card(:acme_on_hold, creator: users(:one))
    ready = create_card(:acme_plan_todo)
    backlog = create_card(:acme_build_todo)
    review = create_card(:acme_plan_doing)
    complete = create_card(:acme_build_done)
    closed = create_card(:acme_plan_todo, closed_at: Time.current, creator: users(:one),
                                          assignee: users(:one))
    Card.create!(title: 'Private', type: :bug, creator: users(:two))

    query = Card::DashboardQuery.new(user: users(:one))
    open_cards = [triage, waiting, ready, backlog, review, complete]
    {
      'assigned' => [triage], 'created' => [waiting], 'open' => open_cards,
      'triage' => [triage], 'waiting' => [waiting], 'ready' => [ready],
      'in-progress' => [review], 'recent' => [*open_cards, closed], 'closed' => [closed]
    }.each do |view, expected|
      assert_equal expected.map(&:id).sort, query.cards(view:).ids.sort, view
    end
  end

  test 'children are found on their own merits, and hidden when asked' do
    parent = create_card(:acme_triage, title: 'Improve booking')
    child = create_card(:acme_triage, title: 'Add a form')
    Card::SetParent.call(card: child, actor: users(:one), parent:)

    all = Card::DashboardQuery.new(user: users(:one))
    assert_equal [parent], all.cards(search: 'booking')
    assert_equal [child], all.cards(search: 'form')
    top = Card::DashboardQuery.new(user: users(:one), hide_children: true)
    assert_empty top.cards(search: 'form')
    assert_equal [parent], top.cards(view: 'open')
  end

  test 'search ignores the preset but keeps both filters and matches literal text' do
    user = users(:one)
    organisation = organisations(:acme)
    project = Project.create!(organisation:, name: 'Printing')
    create_card(:acme_triage, title: '100% coverage', project:)
    create_card(:acme_triage, title: '1000 pages')
    Card.create!(title: '100% personal', type: :bug, creator: user)
    closed = create_card(:acme_build_done, closed_at: Time.current, description: '100% Coverage')

    unfiled = Card::DashboardQuery.new(user:, organisation_id: organisation.id, project_id: 'none')
    assert_equal [closed], unfiled.cards(view: 'waiting', search: ' 100% cOVER ')
    filed = Card::DashboardQuery.new(user:, project_id: project.id)
    assert_equal ['100% coverage'], filed.cards(view: 'closed', search: '100%').pluck(:title)
  end

  test 'ambiguous numbers match every visible repository and qualified references narrow them' do
    dataset = Dataset.create!(imported_at: Time.current)
    first = create_card(:acme_triage)
    second = create_card(:acme_on_hold, closed_at: Time.current)
    hidden = Card.create!(title: 'Hidden', type: :bug, creator: users(:two))
    [first, second, hidden].zip(%w[one two private]).each do |card, repo|
      card.create_source!(dataset:, provider: 'github', scope: "example/#{repo}", external_id: '42',
                          url: "https://github.com/example/#{repo}/issues/42")
    end
    story = create_card(:acme_plan_doing)
    story.create_source!(dataset:, provider: 'shortcut', scope: 'example', external_id: '420',
                         url: 'https://app.shortcut.com/example/story/420')

    query = Card::DashboardQuery.new(user: users(:one))
    assert_equal [first.id, second.id].sort, query.cards(search: '42').ids.sort
    assert_equal [first.id, second.id].sort, query.cards(search: '#42').ids.sort
    assert_equal [first], query.cards(search: 'ONE#42')
    assert_equal [second], query.cards(search: 'example/two#42')
    assert_equal [story], query.cards(search: 'sc-420')
    assert_empty query.cards(search: 'exam')
    assert_equal [first], query.cards(search: first.source.url)
  end

  private

    def create_card(status, **attributes)
      Card.create!(title: 'Card', organisation: organisations(:acme), type: :bug,
                   creator: users(:two), state: statuses(status).id, **attributes)
    end
end
