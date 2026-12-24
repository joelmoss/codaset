# frozen_string_literal: true

require 'test_helper'

# Linking related cards from either one's page. The rules are the commands'.
class CardRelationsControllerTest < ActionDispatch::IntegrationTest
  setup do
    sign_in_as(users(:one))
    @card = card('Booking form')
    @other = card('Date picker')
  end

  def card(title)
    Card.create!(title:, type: :feature, creator: users(:one), organisation: organisations(:acme))
  end

  def submit(selector)
    form = css_select(selector).first
    fields = form.css('input').to_h { [it['name'], it['value']] }
    post form['action'], params: fields.except('authenticity_token')
  end

  test 'links from the search, shows it on both cards, and undoes it' do
    get new_card_relation_path(@card, q: 'picker')
    submit("form[action='#{card_relations_path(@card)}']")
    assert_redirected_to card_path(@card)

    get card_path(@other)
    assert_select "#related-list a[href='#{card_path(@card)}']"
    submit('#related-list form')
    assert_equal 0, CardRelation.count
    follow_redirect!
    submit('card-undo form')
    assert_equal 1, CardRelation.count

    get new_card_relation_path(@card, q: 'picker')
    assert_select "#candidate-#{@other.id}", count: 0
  end

  test 'a repeat is refused on the search, and a link already gone says so' do
    2.times { post card_relations_path(@card), params: { other_id: @other.id } }
    assert_redirected_to new_card_relation_path(@card)
    link = CardRelation.sole
    2.times { delete card_relation_path(@card, link) }
    assert_equal I18n.t('flash.cards.related_gone'), flash[:alert]
  end
end
