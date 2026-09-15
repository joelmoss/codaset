# frozen_string_literal: true

require 'test_helper'

class Sync::BufferTest < ActiveSupport::TestCase
  setup do
    Sync::Buffer.discard!
    @card = Card.create!(title: 'Plan onboarding', type: :feature, creator: users(:one),
                         organisation: organisations(:acme))
  end

  # Records what reached the stream layer. One call per record per flush is the property under
  # test, so this counts calls rather than inspecting the store.
  #
  # Hand-rolled rather than Object#stub: minitest 6 dropped minitest/mock, so `stub` and `Mock`
  # do not exist in this project.
  def capture_appends(&)
    calls = []
    with_append_recorder(calls, &)
    calls
  end

  def with_append_recorder(calls)
    original = Sync::Stream.method(:append)
    Sync::Stream.define_singleton_method(:append) do |entries|
      calls << entries
      entries.transform_values { |_| '1757000000000-0' }
    end
    yield
  ensure
    Sync::Stream.define_singleton_method(:append, original)
  end

  test 'a combined attribute and state change signals exactly once' do
    calls = capture_appends do
      @card.update!(title: 'Renamed', pipeline_id: pipelines(:system_dev).id, state: 'doing')
    end

    assert_equal 1, calls.size, 'the card row and its transition row must merge into one signal'
  end

  test 'a bare transition_to! signals once' do
    calls = capture_appends do
      @card.transition_to!('doing', pipeline_id: pipelines(:system_dev).id)
    end

    assert_equal 1, calls.size
    assert_includes calls.first.keys, "card:#{@card.id}"
  end

  test 'a plain attribute update signals once' do
    calls = capture_appends { @card.update!(title: 'Renamed') }

    assert_equal 1, calls.size
  end

  test 'a rolled back transaction signals nothing' do
    calls = capture_appends do
      Card.transaction do
        @card.update!(title: 'Renamed')
        raise ActiveRecord::Rollback
      end
    end

    assert_empty calls
  end

  test 'a failed validation signals nothing' do
    calls = capture_appends { @card.update(title: '') }

    assert_empty calls
    assert_predicate @card, :invalid?
  end

  # Decision OV2-A. The commit callback never fires on rollback, so nothing clears the entries or
  # the armed flag. Without explicit cleanup the NEXT unit of work in the same execution either
  # publishes the abandoned entry or, seeing the flag, stays silent.
  test 'work after a rollback is not contaminated by it' do
    Card.transaction do
      @card.update!(title: 'Rolled back')
      raise ActiveRecord::Rollback
    end

    assert_equal 0, Sync::Buffer.pending_count, 'rollback must leave nothing buffered'

    other = Card.create!(title: 'Later', type: :bug, creator: users(:one),
                         organisation: organisations(:acme))
    calls = capture_appends { other.update!(title: 'Later still') }

    assert_equal 1, calls.size
    assert_includes calls.first.keys, "card:#{other.id}"
    assert_not_includes calls.first.keys, "card:#{@card.id}",
                        'the rolled back card must not ride along'
  end

  # Decision 3A. ActiveRecord.after_all_transactions_commit runs the block IMMEDIATELY when no
  # joinable transaction is open. Registering before storing would drain an empty buffer and drop
  # the entry with no error and no log. Under transactional tests the test transaction is
  # non-joinable, so a bare add is exactly that case.
  test 'add outside any joinable transaction still signals' do
    assert_empty ActiveRecord.all_open_transactions,
                 'precondition: the transactional-test transaction is non-joinable'

    calls = capture_appends { Sync::Buffer.add(@card, operation: :update) }

    assert_equal 1, calls.size, 'the inline-flush path must not swallow the entry'
  end

  test 'two adds outside a transaction signal once each, not once total' do
    calls = capture_appends do
      Sync::Buffer.add(@card, operation: :update)
      Sync::Buffer.add(@card, operation: :update)
    end

    assert_equal 2, calls.size
  end

  test 'destroy signals using the streams the card had before it went' do
    org_stream = "cards:org:#{organisations(:acme).id}"
    calls = capture_appends { @card.destroy! }

    assert_equal 1, calls.size
    assert_includes calls.first.keys, org_stream
  end

  # Decision OV5-A. Publishing happens after the Postgres commit, so a broadcast failure must cost
  # live updates and nothing else. Losing the signal is recoverable — the head id has already
  # advanced and channels transmit current heads on subscribe — but failing a committed write
  # would snap the board back to a state the database disagrees with.
  test 'a broadcast failure does not fail the write' do
    server = ActionCable.server
    original = server.method(:broadcast)
    server.define_singleton_method(:broadcast) { |*| raise Redis::CannotConnectError, 'down' }

    begin
      assert_nothing_raised { @card.update!(title: 'Saved despite a dead pubsub') }
      assert_equal 'Saved despite a dead pubsub', @card.reload.title
    ensure
      server.define_singleton_method(:broadcast, original)
    end
  end

  test 'the head id still advances when the broadcast fails' do
    server = ActionCable.server
    original = server.method(:broadcast)
    server.define_singleton_method(:broadcast) { |*| raise Redis::CannotConnectError, 'down' }

    begin
      @card.update!(title: 'Advances anyway')
    ensure
      server.define_singleton_method(:broadcast, original)
    end

    assert_not_nil Sync::Stream.head(["card:#{@card.id}"])["card:#{@card.id}"],
                   'the id must advance so a reconnecting client still notices'
  end

  test 'an unsaved record buffers nothing' do
    calls = capture_appends do
      Sync::Buffer.add(Card.new(title: 'Unsaved'), operation: :update)
    end

    assert_empty calls
  end

  test 'flush is re-entrant so an entry added while publishing is not lost' do
    Sync::Buffer.discard!
    reentered = false
    card = @card
    original = Sync::Stream.method(:append)

    Sync::Stream.define_singleton_method(:append) do |entries|
      if !reentered
        reentered = true
        Sync::Buffer.add(card, operation: :update)
      end
      entries.transform_values { |_| '1757000000000-0' }
    end

    begin
      Sync::Buffer.add(@card, operation: :update)
    ensure
      Sync::Stream.define_singleton_method(:append, original)
    end

    assert reentered
    assert_equal 0, Sync::Buffer.pending_count, 'the re-entrant add must have flushed too'
  end

  # --- Entry#merge precedence -------------------------------------------------------------------

  test 'destroy outranks an update buffered for the same record in one transaction' do
    # RANK exists so the signal describes where the record ENDED UP, not which write happened to
    # be buffered first. Every other test in this file merges same-rank entries, so the branch
    # that actually changes @operation never ran.
    calls = capture_appends do
      Card.transaction do
        @card.update!(title: 'Renamed on the way out')
        @card.destroy!
      end
    end

    assert_equal 1, calls.size
    assert_equal :destroy, calls.first.values.first[:operation]
  end

  test 'create outranks a later update, because the record is still new to every client' do
    calls = capture_appends do
      Card.transaction do
        card = Card.create!(title: 'Born and renamed', type: :feature, creator: users(:one),
                            organisation: organisations(:acme))
        card.update!(title: 'Renamed')
      end
    end

    assert_equal :create, calls.first.values.first[:operation]
  end

  test 'the first actor seen wins, so a nested write does not reattribute the change' do
    calls = capture_appends do
      Current.set(session: Session.create!(user: users(:one), user_agent: 't',
                                           ip_address: '127.0.0.1')) do
        @card.update!(title: 'Mine')

        Current.set(session: Session.create!(user: users(:two), user_agent: 't',
                                             ip_address: '127.0.0.1')) do
          @card.update!(title: 'Touched by someone else')
        end
      end
    end

    assert_equal users(:one).id, calls.first.values.first[:actor_id]
  end
end
