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

  test 'losing access mid-session stops the roster, it does not run until the tab closes' do
    # The subscribe-time check cannot see a membership revoked an hour later, and presence is the
    # one thing here that PUSHES rather than signalling — the roster it broadcasts carries every
    # member's email address. A connection nobody re-checks keeps receiving them.
    room = Sync::Streams.for_user(@user).first
    subscribe(room:)
    assert_equal [@user.id], Sync::Presence.user_ids(room)

    @user.organisation_memberships.destroy_all
    @user.reload

    subscription.send(:beat_presence)

    assert_empty Sync::Presence.user_ids(room), 'they were left in a room they can no longer open'
    assert_empty subscription.streams, 'the stream kept pushing rosters after access was revoked'
  end

  test 'a beat with access intact keeps the subscription alive' do
    room = Sync::Streams.for_user(@user).first
    subscribe(room:)

    subscription.send(:beat_presence)

    assert_equal [@user.id], Sync::Presence.user_ids(room)
    assert_includes subscription.streams, "presence:#{room}"
  end

  test 'a broadcast that failed is sent again on the next beat' do
    room = Sync::Streams.for_user(@user).first
    subscribe(room:)

    # Somebody else arrives, so the roster really has moved and the "nothing changed" guard cannot
    # be what drops the beat.
    Sync::Presence.heartbeat(room, user_id: users(:two).id, connection_id: 'other')

    with_broadcast(->(*) { raise 'redis went away' }) { subscription.send(:beat_presence) }

    sent = []
    with_broadcast(->(*args) { sent << args }) { subscription.send(:beat_presence) }

    # Caching the roster before rendering it counted the rescued failure as delivered, so this beat
    # compared equal and sent nothing — the stack stayed wrong until somebody else came or went.
    assert_equal 1, sent.size
  end

  test 'unsubscribing removes them again' do
    room = Sync::Streams.for_user(@user).first
    subscribe(room:)

    unsubscribe

    assert_empty Sync::Presence.user_ids(room)
  end

  private

    # Hand-rolled rather than Object#stub: minitest 6 dropped minitest/mock, so `stub` does not
    # exist in this project.
    def with_broadcast(replacement)
      server = ActionCable.server
      server.define_singleton_method(:broadcast) { |*args| replacement.call(*args) }
      yield
    ensure
      server.singleton_class.remove_method(:broadcast)
    end
end
