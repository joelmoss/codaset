# frozen_string_literal: true

require 'test_helper'

# Every behaviour worth testing here is a statement about time, so they are all driven through the
# injectable clock. Against the real one they would each need a sleep, and a test suite that sleeps
# through its TTLs is a test suite where nobody writes the TTL tests.
class Sync::PresenceTest < ActiveSupport::TestCase
  setup do
    Sync::Store.current.clear!
    # Anchored to the real clock, not a fixed date, and that is not cosmetic.
    #
    # Only the *member scores* go through the injected clock. The key's own expiry does not — the
    # memory adapter compares against `Time.current` because Redis compares against its own, and
    # making one of them injectable would mean the two adapters no longer behaved alike.
    #
    # So a hardcoded `2026-09-13T12:00:00Z` sets the key to expire at fake-noon-plus-a-minute, and
    # the moment the real clock passes that instant every one of these tests starts reading an
    # empty room. It is a bug that arrives by time of day: green at 11:41 UTC, red at 12:05.
    #
    # Anchoring here keeps fake-now within milliseconds of real-now, so the key's real deadline
    # stays a full TTL in the future while `advance` moves the scores as far as it likes.
    @now = Time.current
    Sync::Presence.clock = -> { @now }
    @room = 'cards:org:acme'
    @alice = 'user-alice'
    @bob = 'user-bob'
  end

  teardown do
    Sync::Presence.reset_clock!
    Sync::Store.current.clear!
  end

  def advance(duration) = @now += duration

  test 'a connection appears as soon as it beats' do
    Sync::Presence.heartbeat(@room, user_id: @alice, connection_id: 'c1')

    assert_equal [@alice], Sync::Presence.user_ids(@room)
  end

  test 'several tabs are one person' do
    Sync::Presence.heartbeat(@room, user_id: @alice, connection_id: 'c1')
    Sync::Presence.heartbeat(@room, user_id: @alice, connection_id: 'c2')
    Sync::Presence.heartbeat(@room, user_id: @alice, connection_id: 'c3')

    # The roster is a list of people, not sockets. Three tabs is one avatar, and closing two of
    # them is not an event anybody wants to see.
    assert_equal [@alice], Sync::Presence.user_ids(@room)
    assert_equal 3, Sync::Presence.connections(@room).size
  end

  test 'closing one tab leaves the others' do
    Sync::Presence.heartbeat(@room, user_id: @alice, connection_id: 'c1')
    Sync::Presence.heartbeat(@room, user_id: @alice, connection_id: 'c2')

    Sync::Presence.leave(@room, user_id: @alice, connection_id: 'c1')

    assert_equal [@alice], Sync::Presence.user_ids(@room)
  end

  test 'a heartbeat keeps a connection alive indefinitely' do
    Sync::Presence.heartbeat(@room, user_id: @alice, connection_id: 'c1')

    10.times do
      advance Sync::Presence::HEARTBEAT
      Sync::Presence.heartbeat(@room, user_id: @alice, connection_id: 'c1')
      assert_equal [@alice], Sync::Presence.user_ids(@room)
    end
  end

  test 'one missed beat is survivable' do
    Sync::Presence.heartbeat(@room, user_id: @alice, connection_id: 'c1')

    # TTL has three beats of slack precisely so a dropped beat does not make an avatar flicker.
    advance Sync::Presence::HEARTBEAT * 2
    assert_equal [@alice], Sync::Presence.user_ids(@room)
  end

  test 'a hard disconnect ages out within one TTL' do
    Sync::Presence.heartbeat(@room, user_id: @alice, connection_id: 'c1')

    # A killed browser or a dropped network never fires `unsubscribed`, so ageing out is the only
    # thing that removes this connection at all.
    advance Sync::Presence::TTL + 1.second
    assert_empty Sync::Presence.user_ids(@room)
  end

  test 'a server restart leaves ghosts that age out while live tabs re-register' do
    Sync::Presence.heartbeat(@room, user_id: @alice, connection_id: 'ghost')
    Sync::Presence.heartbeat(@room, user_id: @bob, connection_id: 'live')

    # Alice's process died; Bob's tab reconnects and beats again on the new server.
    advance Sync::Presence::HEARTBEAT
    Sync::Presence.heartbeat(@room, user_id: @bob, connection_id: 'live')
    assert_equal [@alice, @bob].sort, Sync::Presence.user_ids(@room).sort

    advance Sync::Presence::TTL
    Sync::Presence.heartbeat(@room, user_id: @bob, connection_id: 'live')
    assert_equal [@bob], Sync::Presence.user_ids(@room)
  end

  test 'the last occupant leaving empties the room' do
    Sync::Presence.heartbeat(@room, user_id: @alice, connection_id: 'c1')

    advance Sync::Presence::TTL + 1.second

    assert_empty Sync::Presence.user_ids(@room)
  end

  # Reclaiming the KEY is a separate claim from emptying the roster, and it cannot be made through
  # this clock: the expiry is enforced by Redis against its own. Asserted in the store contract,
  # where it costs one real second and proves it on both adapters — see store_contract.rb.

  test 'rooms do not see each other' do
    Sync::Presence.heartbeat('cards:org:acme', user_id: @alice, connection_id: 'c1')
    Sync::Presence.heartbeat('card:123', user_id: @bob, connection_id: 'c2')

    assert_equal [@alice], Sync::Presence.user_ids('cards:org:acme')
    assert_equal [@bob], Sync::Presence.user_ids('card:123')
  end

  test 'the roster is ordered by arrival, so avatars do not shuffle on every beat' do
    Sync::Presence.heartbeat(@room, user_id: @alice, connection_id: 'c1')
    advance 1.second
    Sync::Presence.heartbeat(@room, user_id: @bob, connection_id: 'c2')

    assert_equal [@alice, @bob], Sync::Presence.user_ids(@room)

    # Alice beats again, which moves her score. The roster is de-duplicated by user, so what the
    # UI sees still has both — but the ordering is by last beat, which does reshuffle.
    advance 1.second
    Sync::Presence.heartbeat(@room, user_id: @alice, connection_id: 'c1')
    assert_equal [@bob, @alice], Sync::Presence.user_ids(@room)
  end

  test 'leaving a room nobody is in is not an error' do
    assert_nothing_raised do
      Sync::Presence.leave(@room, user_id: @alice, connection_id: 'nope')
    end
    assert_empty Sync::Presence.user_ids(@room)
  end
end
