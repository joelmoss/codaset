# frozen_string_literal: true

require 'test_helper'
require_relative 'store_contract'

# Runs the same contract against real Redis. Skipped when REDIS_URL is unset so the suite never
# requires a running container, but exercised in development and CI where one exists — the two
# adapters diverging is the failure this guards. CI fails without one, rather than passing untested.
class Sync::StoreRedisTest < ActiveSupport::TestCase
  include Sync::StoreContract

  def build_store
    skip('REDIS_URL not set') if ENV['REDIS_URL'].blank? && ENV['GITHUB_ACTIONS'].blank?

    # Namespaced per process. Workers are forks sharing one Redis, and `clear!` deletes by
    # wildcard, so without this one worker's setup wipes another's stream mid-test.
    Sync::Store::Redis.new(url: ENV.fetch('REDIS_URL'), pool_size: 2,
                           namespace: "test-#{Process.pid}:")
  end

  test 'an unreachable redis degrades instead of raising' do
    store = Sync::Store::Redis.new(url: 'redis://127.0.0.1:6', pool_size: 1)

    assert_nothing_raised do
      assert_empty store.append({ 'a' => {} })
      assert_equal({ 'a' => nil }, store.head(['a']))
    end
    assert_not store.available?, 'a failure must open the circuit'
  end

  test 'field locks degrade too, instead of hammering a redis that is already down' do
    # The expiring-set trio is the lock path: a claim on every focus and a refresh every ten
    # seconds, so it is the busiest caller here. Without the circuit check it was also the only one
    # that would not back off during an outage.
    store = Sync::Store::Redis.new(url: 'redis://127.0.0.1:6', pool_size: 1)
    store.append({ 'a' => {} })
    assert_not store.available?

    assert_nothing_raised do
      assert_nil store.mark('card', 'title:alice:c1')
      assert_empty store.members('card')
      assert_nil store.forget('card', 'title:alice:c1')
    end
  end

  # Only the operator clears the store, after a dataset reset. Old heads and field locks would
  # outlive their IDs, so a failure must reach them instead of degrading.
  test 'clearing an unreachable redis raises, even with the circuit already open' do
    store = Sync::Store::Redis.new(url: 'redis://127.0.0.1:6399/0', pool_size: 1)

    assert_raises(Redis::CannotConnectError) { store.clear! }
    assert_not store.available?
    assert_raises(Redis::CannotConnectError) { store.clear! }
  end

  test 'the printed recovery command fails while redis is down' do
    env = { 'RAILS_ENV' => 'development', 'REDIS_URL' => 'redis://127.0.0.1:6399/0' }
    _, status = Open3.capture2e(env, 'bin/rails', 'runner', 'Sync::Store.clear!',
                                chdir: Rails.root.to_s)

    assert_not status.success?
  end

  test 'the circuit closes again once CIRCUIT_OPEN_FOR has passed' do
    # Opening is half the contract. A breaker that never re-closes is just an outage that outlives
    # its cause.
    store = Sync::Store::Redis.new(url: 'redis://127.0.0.1:6', pool_size: 1)
    store.append({ 'a' => {} })
    assert_not store.available?

    travel Sync::Store::Redis::CIRCUIT_OPEN_FOR + 1.second do
      assert_predicate store, :available?, 'the circuit must re-close so recovery is automatic'
    end
  end
end
