# frozen_string_literal: true

require 'test_helper'

class Sync::StreamTest < ActiveSupport::TestCase
  setup { Sync::Store.clear! }

  # The bug this file exists to prevent: Redis ids are "<ms>-<seq>" strings, and String#<=> puts
  # "…-10" BEFORE "…-2". Compare them as text and a burst of ten writes inside one millisecond
  # silently stops applying after the ninth, while the client believes it is current.
  test 'ordering is numeric on both halves, not lexicographic' do
    assert Sync::Stream.newer?('1757000000000-10', '1757000000000-2'),
           'sequence 10 must be newer than sequence 2'
    assert_not Sync::Stream.newer?('1757000000000-2', '1757000000000-10')
  end

  test 'a later millisecond is newer regardless of sequence' do
    assert Sync::Stream.newer?('1757000000001-0', '1757000000000-99')
  end

  test 'an identical id is not newer' do
    assert_not Sync::Stream.newer?('1757000000000-3', '1757000000000-3')
  end

  test 'a client holding nothing treats any id as newer' do
    assert Sync::Stream.newer?('1757000000000-0', nil)
  end

  test 'a missing candidate is never newer' do
    assert_not Sync::Stream.newer?(nil, '1757000000000-0')
    assert_not Sync::Stream.newer?(nil, nil)
  end

  # A head BELOW what the client holds means Redis was flushed or restored from an older snapshot.
  # Without noticing, those clients sit at a high-water mark the server can never reach again.
  test 'a regressed head is detected' do
    assert Sync::Stream.regressed?('1757000000000-1', '1757000000000-9')
    assert Sync::Stream.regressed?('1757000000000-0', '1757000000001-0')
  end

  test 'equal or advancing heads are not regressions' do
    assert_not Sync::Stream.regressed?('1757000000000-9', '1757000000000-9')
    assert_not Sync::Stream.regressed?('1757000000001-0', '1757000000000-9')
    assert_not Sync::Stream.regressed?(nil, '1757000000000-9')
  end

  test 'append returns an id per stream and head reads it back' do
    ids = Sync::Stream.append('cards:org:x' => { a: 1 }, 'card:y' => { a: 1 })

    assert_equal %w[cards:org:x card:y].sort, ids.keys.sort
    assert_equal ids, Sync::Stream.head(%w[cards:org:x card:y])
  end

  test 'head is nil for a stream nothing has written to' do
    assert_nil Sync::Stream.head(['cards:org:never'])['cards:org:never']
  end

  test 'ids advance monotonically within a stream, including inside one millisecond' do
    ids = Array.new(12) { Sync::Stream.append('cards:org:x' => {})['cards:org:x'] }

    ids.each_cons(2) do |earlier, later|
      assert Sync::Stream.newer?(later, earlier), "#{later} should be newer than #{earlier}"
    end
  end

  test 'append with nothing to append is a no-op' do
    assert_empty Sync::Stream.append({})
    assert_empty Sync::Stream.head([])
  end
end
