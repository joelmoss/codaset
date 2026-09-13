# frozen_string_literal: true

# The contract both Sync::Store adapters must satisfy, run against each of them.
#
# Two adapters is a liability unless they genuinely behave alike — dev and production run Redis
# while the suite runs memory, so any divergence shows up as "passes locally, wrong in production",
# which is the exact failure mode this whole feature exists to remove. Including this module in a
# test case is what keeps them honest.
#
# Implementors define `build_store`.
module Sync::StoreContract
  extend ActiveSupport::Concern

  included do
    setup do
      @store = build_store
      skip('store unavailable') if !@store.available?
      @store.clear!
    end

    teardown { @store&.clear! }

    test 'append returns one id per stream' do
      ids = @store.append({ 'a' => { n: 1 }, 'b' => { n: 2 } })

      assert_equal %w[a b].sort, ids.keys.sort
      assert(ids.values.all? { |id| id.match?(/\A\d+-\d+\z/) })
    end

    test 'head reads back the most recent id' do
      @store.append({ 'a' => { n: 1 } })
      latest = @store.append({ 'a' => { n: 2 } })['a']

      assert_equal({ 'a' => latest }, @store.head(['a']))
    end

    test 'head is nil for an unknown stream' do
      assert_equal({ 'nope' => nil }, @store.head(['nope']))
    end

    test 'ids never go backwards within a stream' do
      ids = Array.new(15) { @store.append({ 'a' => {} })['a'] }
      pairs = ids.map { |id| id.split('-').map(&:to_i) }

      pairs.each_cons(2) do |earlier, later|
        assert_equal(-1, earlier <=> later,
                     "#{later.join('-')} must follow #{earlier.join('-')}")
      end
    end

    test 'streams are independent' do
      @store.append({ 'a' => {} })
      heads = @store.head(%w[a b])

      assert_not_nil heads['a']
      assert_nil heads['b']
    end

    test 'empty input is a no-op rather than an error' do
      assert_empty @store.append({})
      assert_empty @store.head([])
    end

    # --- Expiring sets ---------------------------------------------------------------------
    #
    # Presence leans on every one of these, and the two adapters disagreeing about any of them
    # would mean presence behaves one way in the suite and another in production.

    test 'members come back in score order' do
      base = Time.current
      @store.mark('room', 'c', at: base + 2)
      @store.mark('room', 'a', at: base)
      @store.mark('room', 'b', at: base + 1)

      assert_equal %w[a b c], @store.members('room')
    end

    test 'touching an existing member moves it rather than duplicating it' do
      base = Time.current
      @store.mark('room', 'a', at: base)
      @store.mark('room', 'b', at: base + 1)
      @store.mark('room', 'a', at: base + 2)

      assert_equal %w[b a], @store.members('room')
    end

    test 'since drops members older than the floor' do
      base = Time.current
      @store.mark('room', 'stale', at: base - 120)
      @store.mark('room', 'fresh', at: base)

      # A hard disconnect never fires unsubscribed, so ageing out on read is the only thing that
      # removes that member at all.
      assert_equal ['fresh'], @store.members('room', since: base - 60)
    end

    test 'a stale member is gone for good once read past' do
      base = Time.current
      @store.mark('room', 'stale', at: base - 120)
      @store.members('room', since: base - 60)

      assert_empty @store.members('room')
    end

    test 'forget removes one member and leaves the rest' do
      @store.mark('room', 'a')
      @store.mark('room', 'b')
      @store.forget('room', 'a')

      assert_equal ['b'], @store.members('room')
    end

    test 'rooms are independent, and an unknown room is empty' do
      @store.mark('room-1', 'a')

      assert_equal ['a'], @store.members('room-1')
      assert_empty @store.members('room-2')
    end

    test 'forgetting an absent member is not an error' do
      assert_nothing_raised { @store.forget('room', 'nobody') }
    end

    test 'a set is not a stream' do
      @store.mark('room', 'a')

      # Separate key spaces. They share a store and nothing else.
      assert_nil @store.head(['room'])['room']
    end

    # The one assertion that has to use the real clock: the key's expiry is enforced by the store
    # against its own clock, not by anything the app can inject. It matters because when the last
    # occupant of a room leaves there is nobody left to sweep it, and an empty sorted set still
    # costs a key — so without this a busy app accumulates one key per room it has ever shown.
    test 'a set with no fresh writes is reclaimed once its ttl passes' do
      @store.mark('room', 'a', ttl: 1)
      assert_equal ['a'], @store.members('room')

      sleep 1.2

      assert_empty @store.members('room')
    end

    test 'retention keeps the head correct' do
      last = nil
      5.times { last = @store.append({ 'a' => {} }, maxlen: 2)['a'] }

      assert_equal last, @store.head(['a'])['a']
    end
  end
end
