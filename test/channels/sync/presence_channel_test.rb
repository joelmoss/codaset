# frozen_string_literal: true

require 'test_helper'

class Sync::PresenceChannelTest < ActionCable::Channel::TestCase
  tests Sync::PresenceChannel

  setup do
    Sync::Store.current.clear!
    @user = users(:one)
    @session = Session.create!(user: @user, user_agent: 'test', ip_address: '127.0.0.1')
    stub_connection current_user: @user, current_session: @session
  end

  teardown { Sync::Store.current.clear! }

  test 'subscribes to a board room the viewer belongs to' do
    room = Sync::Streams.for_user(@user).first

    subscribe(room:)

    assert_predicate subscription, :confirmed?
    assert_includes subscription.streams, "presence:#{room}"
  end

  test 'a board room in an organisation the viewer is not in is rejected' do
    # A small leak, but a real one: it would tell you who is looking at a board you cannot open.
    subscribe(room: "cards:org:#{organisations(:globex).id}")

    assert_predicate subscription, :rejected?
  end

  test 'subscribes to a card room the viewer can open' do
    card = Card.create!(title: 'Visible', type: :feature, creator: @user,
                        organisation: organisations(:acme))

    subscribe(room: "card:#{card.id}")

    assert_predicate subscription, :confirmed?
  end

  test 'a card room the viewer cannot open is rejected' do
    other = Current.set(session: nil) do
      Card.create!(title: 'Theirs', type: :feature, creator: users(:two),
                   organisation: organisations(:globex))
    end

    subscribe(room: "card:#{other.id}")

    assert_predicate subscription, :rejected?
  end

  test 'an invented room name is rejected' do
    subscribe(room: 'presence:everything')

    assert_predicate subscription, :rejected?
  end

  test 'a missing room is rejected rather than tracked as an empty string' do
    subscribe

    assert_predicate subscription, :rejected?
  end

  test 'subscribing registers the viewer in the room' do
    room = Sync::Streams.for_user(@user).first

    subscribe(room:)

    assert_equal [@user.id], Sync::Presence.user_ids(room)
  end

  test 'unsubscribing removes them again' do
    room = Sync::Streams.for_user(@user).first
    subscribe(room:)

    unsubscribe

    assert_empty Sync::Presence.user_ids(room)
  end
end
