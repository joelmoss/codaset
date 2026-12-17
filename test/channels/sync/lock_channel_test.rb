# frozen_string_literal: true

require 'test_helper'

class Sync::LockChannelTest < ActionCable::Channel::TestCase
  tests Sync::LockChannel

  setup do
    Sync::Store.current.clear!
    @user = users(:one)
    @session = Session.create!(user: @user, user_agent: 'test', ip_address: '127.0.0.1')
    stub_connection current_user: @user, current_session: @session

    @card = Card.create!(title: 'Shared', type: :feature, creator: @user,
                         organisation: organisations(:acme))
  end

  teardown { Sync::Store.current.clear! }

  test 'subscribes to a card the viewer can open' do
    subscribe(card_id: @card.id)

    assert_predicate subscription, :confirmed?
    assert_includes subscription.streams, "locks:card:#{@card.id}"
  end

  test 'a card the viewer cannot open is rejected' do
    other = Current.set(session: nil) do
      Card.create!(title: 'Theirs', type: :feature, creator: users(:two),
                   organisation: organisations(:globex))
    end

    subscribe(card_id: other.id)

    assert_predicate subscription, :rejected?
  end

  test 'a missing card id is rejected rather than tracked against nothing' do
    subscribe

    assert_predicate subscription, :rejected?
  end

  test 'claiming a field records the viewer as its holder' do
    subscribe(card_id: @card.id)

    subscription.claim('field' => 'title')

    assert_equal({ 'title' => @user.id }, Sync::Lock.holders(@card.id))
  end

  test 'the holder is the connected user, never whoever the message names' do
    # The claim carries a field and nothing else. A forged holder would let someone put another
    # person's name on a field they are not in.
    subscribe(card_id: @card.id)

    subscription.claim('field' => 'title', 'user_id' => users(:two).id)

    assert_equal({ 'title' => @user.id }, Sync::Lock.holders(@card.id))
  end

  test 'a field outside the allowlist claims nothing' do
    # An unknown name would take a lock that no blur ever releases, because no element on the page
    # corresponds to it.
    subscribe(card_id: @card.id)

    subscription.claim('field' => 'created_at')
    subscription.claim('field' => '')

    assert_empty Sync::Lock.holders(@card.id)
  end

  test 'releasing gives the field back' do
    subscribe(card_id: @card.id)
    subscription.claim('field' => 'title')

    subscription.release('field' => 'title')

    assert_empty Sync::Lock.holders(@card.id)
  end

  test 'a closing tab releases everything it held, without waiting for the TTL' do
    # A closed tab blurs nothing. Waiting a full TTL to free fields we already know are abandoned
    # is the difference between the warning meaning something and meaning nothing.
    subscribe(card_id: @card.id)
    subscription.claim('field' => 'title')
    subscription.claim('field' => 'description')

    unsubscribe

    assert_empty Sync::Lock.holders(@card.id)
  end

  test 'claiming on a rejected subscription records nothing and does not raise' do
    # `@card_id` is nil when subscribe rejected, and the actions are reachable from the client
    # regardless. Without the guard this would claim against "lock:card:" — a real key, shared by
    # every rejected connection, that nothing would ever release.
    other = Current.set(session: nil) do
      Card.create!(title: 'Theirs', type: :feature, creator: users(:two),
                   organisation: organisations(:globex))
    end
    subscribe(card_id: other.id)
    assert_predicate subscription, :rejected?

    assert_nothing_raised do
      subscription.claim('field' => 'title')
      subscription.release('field' => 'title')
    end

    assert_empty Sync::Lock.holders(other.id)
    assert_empty Sync::Lock.holders('')
  end

  test 'a tab that never focused anything still unsubscribes cleanly' do
    # The common case: someone opens a card, reads it, closes it. `@held` was never initialised,
    # and `unsubscribed` iterates it.
    subscribe(card_id: @card.id)

    assert_nothing_raised { unsubscribe }
    assert_empty Sync::Lock.holders(@card.id)
  end

  test 'subscribing broadcasts the current holders, so a late arrival is not blind' do
    assert_broadcast_on("locks:card:#{@card.id}", type: 'locks', fields: {}) do
      subscribe(card_id: @card.id)
    end
  end

  # Holder broadcasts arrive from other tabs' `unsubscribed` while a reset holds TRUNCATE's
  # locks. Checking visibility then would block a cable worker and a pool connection until commit.
  test 'a signal arriving during replacement is skipped without reading the database' do
    subscribe(card_id: @card.id)
    signal = { 'type' => 'locks', 'fields' => { 'title' => users(:two).id } }
    operator = ApplicationRecord.connection_db_config.new_connection
    Dogfood::Maintenance.replace(operator) do
      assert_no_queries_match(/cards/) { subscription.send(:relay, signal) }
    end
    assert_empty transmissions

    subscription.send(:relay, signal)
    assert_equal [signal], transmissions
  ensure
    operator&.disconnect!
  end

  test 'a claim broadcasts the new holder map to everyone on the card' do
    subscribe(card_id: @card.id)

    assert_broadcast_on("locks:card:#{@card.id}",
                        type: 'locks', fields: { 'title' => @user.id }) do
      subscription.claim('field' => 'title')
    end
  end
end
