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

    test 'retention keeps the head correct' do
      last = nil
      5.times { last = @store.append({ 'a' => {} }, maxlen: 2)['a'] }

      assert_equal last, @store.head(['a'])['a']
    end
  end
end
