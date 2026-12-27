# frozen_string_literal: true

require 'test_helper'
require 'test_helpers/query_count_helper'

# Children in the lists people work from: marked with their parent, and hidden on request without
# changing what a column's limit counts. What the dashboard matches is Card::DashboardQuery's.
class ChildCardsInListsTest < ActionDispatch::IntegrationTest
  include QueryCountHelper

  setup do
    sign_in_as(users(:one))
    @triage = bug_triage
    @delivery = delivery
    @platform = two_workflow_project(triage: @triage, delivery_workflow: @delivery)
    @fixing = status_named(@triage, 'Fixing')
    @parent = card('Improve booking')
    @child = child('Booking form')
  end

  def card(title, assignee: users(:one))
    Card.create!(title:, type: :bug, creator: users(:one), project: @platform, assignee:,
                 organisation: organisations(:acme), state: @fixing.id,
                 starting_workflow_id: @triage.id)
  end

  def child(title, **)
    card(title, **).tap { Card::SetParent.call(card: it, actor: users(:one), parent: @parent) }
  end

  def board(**) = cards_path(project_id: @platform.id, workflow_id: @triage.id, **)

  def by_category(**)
    organisation_project_path(@platform.organisation, @platform, layout: 'board', **)
  end

  def link_to_child = "a[href='#{card_path(@child)}']"

  test 'every list links a child to its parent, and only a child' do
    [board, cards_path(workflow_id: @triage.id, across: 'organisation'), by_category,
     root_path(tab: 'open'), root_path(layout: 'board'), root_path(q: 'form'),
     organisation_path(@platform.organisation, tab: 'created'),
     organisation_project_path(@platform.organisation, @platform, tab: 'created')].each do |path|
      get path
      assert_select link_to_child, { minimum: 1 }, path
      assert_select '[data-parent-link]', { count: 1 }, path
      assert_select "[data-parent-link][href='#{card_path(@parent)}']", text: /Improve booking/
    end
  end

  test 'boards and the dashboard hide children, and say so in the link that shows them again' do
    [board, by_category, root_path(tab: 'open'), root_path(q: 'booking', project_id: @platform.id)]
      .each do |path|
      get "#{path}#{path.include?('?') ? '&' : '?'}children=hidden"
      assert_response :ok
      assert_select link_to_child, { count: 0 }, path
      assert_select "a[href='#{card_path(@parent)}']", { minimum: 1 }, path
    end
  end

  test 'a hidden child still counts towards the limit, and the column says so' do
    @fixing.update!(card_limit: 2, card_limit_blocks: true)
    get board(children: 'hidden')

    assert_select "#column-#{@fixing.id}[data-total='2'] #count-#{@fixing.id}", text: '2 / 2'
    assert_select "#hidden-#{@fixing.id}",
                  text: I18n.t('cards.filters.hidden_in_limit.one')
    assert_select '[id^=hidden-]', count: 1

    @fixing.update!(card_limit: nil)
    get board(children: 'hidden')
    assert_select "#count-#{@fixing.id}", text: '1'
    assert_select "#hidden-#{@fixing.id}", text: I18n.t('cards.filters.hidden.one')
  end

  test 'the filter stays through the board links, and a refetch leaves no trace in them' do
    get board(children: 'hidden', sync_fragment: 1)

    links = css_select('nav[aria-label=Board] a').pluck('href')
    assert_predicate links, :many?
    assert_empty(links.reject { it.include?('children=hidden') })
    show = css_select('a').find { it.text == I18n.t('cards.child_filter.show') }['href']
    assert_equal board, show
  end

  test 'choosing a project from the picker keeps the filter' do
    Project.create!(name: 'Another', organisation: organisations(:acme))
    get cards_path(children: 'hidden')

    assert_select 'main li a[href=?]', cards_path(project_id: @platform.id, children: 'hidden')
  end

  test 'the dashboard keeps the filter with the others, and can clear it' do
    get root_path(tab: 'open', project_id: @platform.id, children: 'hidden')

    assert_select 'input[type=checkbox][name=children][checked]'
    tabs = css_select('[data-card-views] a').pluck('href')
    assert_empty(tabs.reject { it.include?('children=hidden') })
    assert_select 'a[href=?]', root_path(tab: 'open'), text: 'Clear filters'
    assert_select '[data-card-views] a[aria-current=page]', text: /1/
  end

  test 'more children and parents cost a list no more queries' do
    paths = [board, board(children: 'hidden'), by_category, root_path(tab: 'open')]
    paths.each { get it }
    before = paths.map { |path| count_queries { get path } }
    5.times do |i|
      other = card("Parent #{i}")
      Card::SetParent.call(card: card("Child #{i}"), actor: users(:one), parent: other)
    end

    assert_equal(before, paths.map { |path| count_queries { get path } })
  end
end
