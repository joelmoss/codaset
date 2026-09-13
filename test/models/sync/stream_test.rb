# frozen_string_literal: true

require 'test_helper'

class Sync::StreamTest < ActiveSupport::TestCase
  setup { Sync::Store.clear! }

  # Ids come back out of `head` exactly as they went in, because equality is the only comparison
  # anything performs on them. Ordering lives in Redis, which generates them monotonically per
  # stream; nothing on the Ruby side ranks two ids, and the client's rule is deliberately
  # direction-blind — `id !== held` refetches, either way. See Sync::Streams and sequencer.js.
  test 'append returns an id per stream and head reads it back' do
    ids = Sync::Stream.append('cards:org:x' => { a: 1 }, 'card:y' => { a: 1 })

    assert_equal %w[cards:org:x card:y].sort, ids.keys.sort
    assert_equal ids, Sync::Stream.head(%w[cards:org:x card:y])
  end

  test 'head is nil for a stream nothing has written to' do
    assert_nil Sync::Stream.head(['cards:org:never'])['cards:org:never']
  end

  test 'append with nothing to append is a no-op' do
    assert_empty Sync::Stream.append({})
    assert_empty Sync::Stream.head([])
  end
end
