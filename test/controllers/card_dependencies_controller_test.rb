# frozen_string_literal: true

require 'test_helper'
require 'test_helpers/query_count_helper'

# Linking cards that block each other, from either one's page. The rules are the commands'.
class CardDependenciesControllerTest < ActionDispatch::IntegrationTest
  include QueryCountHelper

  setup do
    @foreign = Card.create!(title: 'Abroad', type: :bug, creator: users(:two),
                            organisation: organisations(:globex))
    sign_in_as(users(:one))
    @card = card('Booking form')
    @other = card('Date picker')
  end

  def card(title)
    Card.create!(title:, type: :feature, creator: users(:one), organisation: organisations(:acme))
  end

  def add(as, other = @other)
    post card_dependencies_path(@card), params: { as:, other_id: other.id }
  end

  def links = CardDependency.pluck(:blocker_id, :blocked_id)

  def submit(selector)
    form = css_select(selector).first
    fields = form.css('input').to_h { [it['name'], it['value']] }
    post form['action'], params: fields.except('authenticity_token')
  end

  test 'adds a link either way round, shown on both cards' do
    add('blocked_by')
    assert_redirected_to card_path(@card)
    assert_equal [[@other.id, @card.id]], links

    get card_path(@card)
    assert_select "[aria-labelledby=blocked_by-title] a[href='#{card_path(@other)}']"
    assert_select "a[href='#dependencies']", text: I18n.t('cards.dependencies.blocked.one')
    get card_path(@other)
    assert_select "[aria-labelledby=blocks-title] a[href='#{card_path(@card)}']"
    assert_select "a[href='#dependencies']", count: 0

    CardDependency.delete_all
    add('blocks')
    assert_equal [[@card.id, @other.id]], links
  end

  test 'a closed blocker is still listed, after the open ones, and no longer blocks' do
    add('blocked_by')
    add('blocked_by', card('Calendar'))
    Card::Close.call(card: @other, actor: users(:one), outcome: outcomes(:acme_wont_do))

    get card_path(@card)
    assert_select "a[href='#dependencies']", text: I18n.t('cards.dependencies.blocked.one')
    assert_equal [nil, ''],
                 css_select('[aria-labelledby=blocked_by-title] li').pluck('data-closed')
  end

  test 'removes from either page, and the undo offered there comes back to it' do
    add('blocks')
    get card_path(@card)
    submit('#dependencies form')
    assert_empty links
    assert_redirected_to card_path(@card)

    follow_redirect!
    submit('card-undo form')
    assert_redirected_to card_path(@card)
    assert_equal [[@card.id, @other.id]], links
  end

  test 'a loop is refused with the way round it' do
    add('blocks')
    add('blocked_by')

    assert_redirected_to new_card_dependency_path(@card, as: 'blocked_by')
    assert_equal I18n.t('commands.refused.dependency_loop',
                        cards: 'Date picker → Booking form → Date picker'), flash[:alert]
    assert_equal 1, links.size
  end

  test 'the search keeps its direction, and leaves out cards already linked that way' do
    add('blocks')
    get new_card_dependency_path(@card, as: 'blocks', q: 'picker')
    assert_select "#candidate-#{@other.id}", count: 0
    assert_select 'form[role=search] input[name=as][value=blocks]'

    get new_card_dependency_path(@card, as: 'blocked_by', q: 'picker')
    assert_select "#candidate-#{@other.id}"
    get new_card_dependency_path(@card, as: 'nonsense')
    assert_response :bad_request
  end

  test 'a card out of reach is never linked, and a link already gone says so' do
    add('blocks', @foreign)
    assert_empty links
    get new_card_dependency_path(@foreign, as: 'blocks')
    assert_response :not_found

    add('blocks')
    link = CardDependency.sole
    delete card_dependency_path(@card, link)
    delete card_dependency_path(@card, link)
    assert_equal I18n.t('flash.cards.dependency_gone'), flash[:alert]
  end

  test 'more dependencies cost the page no more queries for each card' do
    add('blocked_by')
    get card_path(@card)
    before = count_queries { get card_path(@card) }
    3.times { add('blocked_by', card("Blocker #{it}")) }

    # Each adds an entry to the activity, by the same person, and nothing else.
    assert_equal(before, count_queries { get card_path(@card) })
  end
end
