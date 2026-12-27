# frozen_string_literal: true

require 'test_helper'
require 'test_helpers/query_count_helper'

# Blocked cards in the lists people work from: marked, and filtered without changing what a limit
# counts. Which cards are blocked is Card.blocked's.
class BlockedCardsInListsTest < ActionDispatch::IntegrationTest
  include QueryCountHelper

  setup do
    sign_in_as(users(:one))
    @triage = bug_triage
    @platform = two_workflow_project(triage: @triage, delivery_workflow: delivery)
    @fixing = status_named(@triage, 'Fixing')
    @blocker = card('Date picker')
    @blocked = card('Booking form')
    block(@blocked, @blocker)
  end

  def card(title)
    Card.create!(title:, type: :bug, creator: users(:one), project: @platform,
                 assignee: users(:one), organisation: organisations(:acme), state: @fixing.id,
                 starting_workflow_id: @triage.id)
  end

  def block(card, blocker) = Card::AddBlocker.call(card:, actor: users(:one), blocker:)
  def board(**) = cards_path(project_id: @platform.id, workflow_id: @triage.id, **)

  def by_category(**)
    organisation_project_path(@platform.organisation, @platform, layout: 'board', **)
  end

  def link_to(card) = "a[href='#{card_path(card)}']"

  test 'every list says how many open cards a card waits for, in words' do
    block(@blocked, card('Calendar'))
    [board, cards_path(workflow_id: @triage.id, across: 'organisation'), by_category,
     root_path(tab: 'open'), root_path(q: 'form'),
     organisation_path(@platform.organisation, tab: 'created')].each do |path|
      get path
      assert_select '[data-blocked]', { count: 1 }, path
      assert_select '[data-blocked]', text: I18n.t('cards.dependencies.blocked_short', count: 2)
    end
  end

  test 'a closed card is not marked, having nothing left to start' do
    Card::Close.call(card: @blocked, actor: users(:one),
                     outcome: @blocked.workflow.outcomes.first)
    [root_path(tab: 'closed'), card_path(@blocked)].each do |path|
      get path
      assert_select link_to(@blocked), { minimum: 1 }, path if path != card_path(@blocked)
      assert_select "[data-blocked], a[href='#dependencies']", { count: 0 }, path
    end
  end

  test 'filters to blocked cards or the others, and keeps the choice beside the child filter' do
    [board(blocked: 'yes'), by_category(blocked: 'yes'), root_path(tab: 'open', blocked: 'yes'),
     root_path(q: 'i', blocked: 'yes')].each do |path|
      get path
      assert_select link_to(@blocked), { minimum: 1 }, path
      assert_select link_to(@blocker), { count: 0 }, path
    end
    get board(blocked: 'no', children: 'hidden')
    assert_select link_to(@blocked), count: 0
    assert_select 'a[aria-current=true]', text: I18n.t('cards.blocked_filter.only_no')
    assert_select 'a[href=?]', board(blocked: 'yes', children: 'hidden')
    links = css_select('nav[aria-label=Board] a').pluck('href')
    assert_empty(links.reject { it.include?('blocked=no') && it.include?('children=hidden') })
  end

  test 'a filtered card still counts towards the limit, and a hidden blocker still blocks' do
    @fixing.update!(card_limit: 5)
    get board(blocked: 'yes')

    assert_select "#count-#{@fixing.id}", text: '2 / 5'
    assert_select "#hidden-#{@fixing.id}", text: I18n.t('cards.filters.hidden_in_limit.one')
    assert_select '[data-blocked]', count: 1
  end

  test 'more blocked cards cost a list no more queries' do
    paths = [board, board(blocked: 'yes'), by_category, root_path(tab: 'open')]
    paths.each { get it }
    before = paths.map { |path| count_queries { get path } }
    5.times { block(card("Waiting #{it}"), card("Blocker #{it}")) }

    assert_equal(before, paths.map { |path| count_queries { get path } })
  end
end
