# frozen_string_literal: true

require 'test_helper'
require_relative 'store_contract'

# Runs the same contract against real Redis. Skipped when REDIS_URL is unset so the suite never
# requires a running container, but exercised in development and CI where one exists — the two
# adapters diverging is the failure this guards.
class Sync::StoreRedisTest < ActiveSupport::TestCase
  include Sync::StoreContract

  def build_store
    skip('REDIS_URL not set') if ENV['REDIS_URL'].blank?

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
end
