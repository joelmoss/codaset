# frozen_string_literal: true

require 'test_helper'

class Sync::LockTest < ActiveSupport::TestCase
  setup do
    Sync::Store.current.clear!

    # Anchored to the real clock rather than a fixed instant, then advanced only relatively. The
    # memory adapter enforces key expiry against `Time.current`, so a hardcoded fake now is a bomb
    # that goes off when real time passes it. See Sync::PresenceTest.
    @now = Time.current
    Sync::Presence.clock = -> { @now }

    @card = SecureRandom.uuid
    @alice = SecureRandom.uuid
    @bob = SecureRandom.uuid
  end

  teardown do
    Sync::Presence.reset_clock!
    Sync::Store.current.clear!
  end

  def advance(seconds) = @now += seconds

  test 'a claim is visible to everyone reading the card' do
    Sync::Lock.claim(@card, field: 'title', user_id: @alice)

    assert_equal({ 'title' => @alice }, Sync::Lock.holders(@card))
  end

  test 'releasing gives the field straight back' do
    Sync::Lock.claim(@card, field: 'title', user_id: @alice)
    Sync::Lock.release(@card, field: 'title', user_id: @alice)

    assert_empty Sync::Lock.holders(@card)
  end

  test 'a second tab renews rather than competing with the first' do
    # Keyed on the person, not the connection. Opening the same card twice must not lock you out
    # of a field you already hold.
    Sync::Lock.claim(@card, field: 'title', user_id: @alice)
    Sync::Lock.claim(@card, field: 'title', user_id: @alice)

    assert_equal({ 'title' => @alice }, Sync::Lock.holders(@card))
  end

  test 'the earliest live holder wins, so the warning does not flicker' do
    Sync::Lock.claim(@card, field: 'title', user_id: @alice)
    advance 1.second
    Sync::Lock.claim(@card, field: 'title', user_id: @bob)

    assert_equal({ 'title' => @alice }, Sync::Lock.holders(@card))
  end

  test 'different fields are held independently' do
    Sync::Lock.claim(@card, field: 'title', user_id: @alice)
    Sync::Lock.claim(@card, field: 'description', user_id: @bob)

    assert_equal({ 'title' => @alice, 'description' => @bob }, Sync::Lock.holders(@card))
  end

  test 'a hold that is refreshed never lapses' do
    Sync::Lock.claim(@card, field: 'title', user_id: @alice)

    4.times do
      advance Sync::Lock::REFRESH
      Sync::Lock.claim(@card, field: 'title', user_id: @alice)
      assert_equal({ 'title' => @alice }, Sync::Lock.holders(@card))
    end
  end

  test 'a browser that closes without blurring ages out' do
    # The case there is no event for: a closed laptop, a killed tab, a dropped network. A stale
    # lock is worse than no lock, because it tells someone to wait for an editor who left.
    Sync::Lock.claim(@card, field: 'title', user_id: @alice)

    advance Sync::Lock::TTL + 1.second

    assert_empty Sync::Lock.holders(@card)
  end

  test 'an aged-out hold frees the field for the next person' do
    Sync::Lock.claim(@card, field: 'title', user_id: @alice)
    advance Sync::Lock::TTL + 1.second
    Sync::Lock.claim(@card, field: 'title', user_id: @bob)

    assert_equal({ 'title' => @bob }, Sync::Lock.holders(@card))
  end

  test 'locks on one card say nothing about another' do
    other = SecureRandom.uuid
    Sync::Lock.claim(@card, field: 'title', user_id: @alice)

    assert_empty Sync::Lock.holders(other)
  end

  test 'releasing a field nobody holds is not an error' do
    assert_nothing_raised do
      Sync::Lock.release(@card, field: 'title', user_id: @alice)
    end
    assert_empty Sync::Lock.holders(@card)
  end

  test 'a hold survives a missed refresh' do
    # `TTL > REFRESH * 2` is arithmetic, not behaviour — it would pass with the ageing logic
    # entirely removed. What matters is that a dropped refresh does not drop the lock, because on a
    # slow connection that reads as the other person repeatedly starting and stopping.
    Sync::Lock.claim(@card, field: 'title', user_id: @alice)

    advance Sync::Lock::REFRESH * 2
    assert_equal({ 'title' => @alice }, Sync::Lock.holders(@card), 'one missed refresh dropped it')

    Sync::Lock.claim(@card, field: 'title', user_id: @alice)
    advance Sync::Lock::TTL + 1.second
    assert_empty Sync::Lock.holders(@card), 'and it still lapses once nothing refreshes it'
  end
end
