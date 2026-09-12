# frozen_string_literal: true

require 'test_helper'

class Sync::CardChannelTest < ActionCable::Channel::TestCase
  setup do
    @card = Card.create!(title: 'Plan onboarding', type: :feature, creator: users(:one),
                         organisation: organisations(:acme))
  end

  def connect_as(user)
    stub_connection(current_user: user, current_session: user.sessions.create!)
  end

  test 'streams a card the viewer may open' do
    connect_as(users(:one))
    subscribe(card_id: @card.id)

    assert_has_stream "card:#{@card.id}"
  end

  # A client names a CARD, never a stream, and the card is checked against visible_to first.
  test 'rejects a card in an organisation the viewer does not belong to' do
    stranger = User.create!(email_address: 'stranger@example.com')
    connect_as(stranger)
    subscribe(card_id: @card.id)

    assert_predicate subscription, :rejected?
  end

  test 'rejects an unknown card' do
    connect_as(users(:one))
    subscribe(card_id: SecureRandom.uuid)

    assert_predicate subscription, :rejected?
  end

  test 'rejects a missing card id' do
    connect_as(users(:one))
    subscribe

    assert_predicate subscription, :rejected?
  end

  test 'transmits the current head on subscribe' do
    Sync::Stream.append("card:#{@card.id}" => {})
    connect_as(users(:one))
    subscribe(card_id: @card.id)

    payload = transmissions.last
    assert_equal 'heads', payload['type']
    assert_not_nil payload['heads']["card:#{@card.id}"]
  end
end
