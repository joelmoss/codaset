# frozen_string_literal: true

require 'test_helper'
require 'test_helpers/query_count_helper'

# A card's page reads its children and links in batches, however many there are.
class CardRelationshipQueriesTest < ActionDispatch::IntegrationTest
  include QueryCountHelper

  setup do
    sign_in_as users(:one)
    @card = card('Improve booking')
    @project = organisations(:acme).projects.create!(name: 'Website')
  end

  def card(title, **)
    Card.create!(title:, type: :feature, creator: users(:one), organisation: organisations(:acme),
                 assignee: users(:one), **)
  end

  def act(command, card, **)
    result = command.call(card: card.reload, actor: users(:one), **)
    assert_predicate result, :ok?
  end

  def add_each_kind(number)
    act(Card::SetParent, card("Child #{number}", project: @project), parent: @card)
    act(Card::AddBlocker, @card, blocker: card("Blocker #{number}", project: @project))
    act(Card::AddBlocker, card("Waiting #{number}", project: @project), blocker: @card)
    act(Card::AddRelated, @card, related: card("Related #{number}", project: @project))
  end

  test 'more children, dependencies and related cards cost the page no more queries' do
    add_each_kind(0)
    get card_path(@card)
    before = count_queries { get card_path(@card) }
    (1..5).each { add_each_kind(it) }

    assert_equal(before, count_queries { get card_path(@card) })
    assert_response :ok
    assert_select '#children li', count: 6
    assert_select '#dependencies li', count: 12
    assert_select '#related li', count: 6
  end
end
