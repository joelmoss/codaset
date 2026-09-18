# frozen_string_literal: true

module Sync
  # Collects the records touched inside a transaction and signals each one exactly once, after the
  # outermost transaction commits.
  #
  # The buffer exists because a single `card.update(title:, state:)` produces two write events: the
  # card row, and the transition row Stateful appends in its own `after_save`. Both want to signal;
  # the card should signal once. A bare `card.transition_to!` produces only the second, so
  # Transition contributes a trigger too — and that is what makes the merge necessary.
  #
  #   add(card)            add(card via Transition)          commit
  #        │                        │                          │
  #        ▼                        ▼                          ▼
  #   ┌─────────┐              ┌─────────┐              ┌──────────────┐
  #   │ entry   │──── merge ──▶│ entry   │─────────────▶│ XADD + publish│
  #   │ (card)  │              │ (card)  │              │  once per     │
  #   └─────────┘              └─────────┘              │  stream       │
  #                                                      └──────────────┘
  #
  # ## Two ordering rules, both load-bearing
  #
  # **Store the entry before registering the flush.** `ActiveRecord.after_all_transactions_commit`
  # runs the block *immediately* when no joinable transaction is open (see
  # activerecord/lib/active_record.rb — `all_open_transactions` keeps only `open? && joinable?`,
  # and the transactional-test transaction is non-joinable). Register first and the flush drains an
  # empty buffer, clears the slot, and the entry is then written into a hash nobody will ever read:
  # a silently dropped broadcast, no error, no log. Storing first makes the inline path correct
  # without branching on transaction state, and `flush` is re-entrant so the inline case can safely
  # happen once per `add`.
  #
  # **Discard on rollback.** The commit callback never fires on rollback, which is the rollback
  # safety — but it also means nothing clears the entries or the registration flag. Later work in
  # the same execution would then either publish abandoned entries or, seeing the flag, stay
  # silent. Two mechanisms cover it: the buffer is stamped with the transaction that owns it and
  # rebuilt when that changes, and Syncable's `after_rollback` drops the individual record, which
  # is what catches a savepoint rolling back inside a surviving outer transaction.
  module Buffer
    KEY = :sync_buffer

    class << self
      # Called from inside the transaction, by Syncable's after_save/after_destroy and by
      # Transition's after_create.
      def add(record, operation:)
        entry = Entry.build(record, operation:)
        return if entry.nil?

        state = current_state
        state.merge(entry)     # STORE...
        state.arm              # ...THEN register. See the class docs.
        nil
      end

      # Drops one record's pending entry. Syncable calls this from after_rollback.
      def discard(record)
        state = ActiveSupport::IsolatedExecutionState[KEY]
        state&.delete(Entry.key_for(record))
        nil
      end

      # Wholesale reset. Tests, and the ownership check below.
      def discard!
        ActiveSupport::IsolatedExecutionState[KEY] = nil
      end

      def pending_count
        ActiveSupport::IsolatedExecutionState[KEY]&.size || 0
      end

      # Detaches the state before publishing, so an entry added *while* publishing lands in a
      # fresh buffer and gets its own flush rather than being lost or double-sent.
      def flush
        state = ActiveSupport::IsolatedExecutionState[KEY]
        return if state.nil?

        ActiveSupport::IsolatedExecutionState[KEY] = nil
        state.publish
      end

      private

        def current_state
          state = ActiveSupport::IsolatedExecutionState[KEY]
          return state if state&.owned_by?(owner)

          ActiveSupport::IsolatedExecutionState[KEY] = State.new(owner:)
        end

        # The outermost *joinable* transaction is the one whose commit triggers the flush, so it
        # owns the buffer. A savepoint opening or closing underneath it does not change ownership.
        # When it differs from the stamped owner, the previous transaction ended without a commit
        # callback — a rollback — and its entries must not survive into this one.
        def owner = ActiveRecord.all_open_transactions.first
    end

    # One record's pending signal. Entries merge by record, so the card and its transition
    # collapse into a single broadcast.
    class Entry
      RANK = { update: 0, create: 1, destroy: 2 }.freeze

      attr_reader :key, :operation, :streams, :actor_id

      def self.key_for(record) = [record.class.polymorphic_name, record.id]

      def self.build(record, operation:)
        return nil if record.nil? || record.id.nil?

        new(
          key: key_for(record),
          operation:,
          streams: record.sync_streams(snapshots(record, operation)),
          actor_id: Current.user&.id
        )
      end

      # `saved_changes` still holds this save's before/after pairs during after_save, so the old
      # attribute values are recoverable without a second query. On destroy there is no "after".
      def self.snapshots(record, operation)
        attributes = record.attributes
        return Snapshot.new(before: attributes, after: nil) if operation == :destroy

        previous = record.saved_changes.transform_values(&:first)
        Snapshot.new(before: attributes.merge(previous), after: attributes)
      end
      private_class_method :snapshots

      def initialize(key:, operation:, streams:, actor_id:)
        @key = key
        @operation = operation
        @streams = streams
        @actor_id = actor_id
      end

      # Union the streams, keep the strongest operation, keep the first actor we saw.
      def merge(other)
        @streams |= other.streams
        @operation = other.operation if RANK.fetch(other.operation) > RANK.fetch(@operation)
        @actor_id ||= other.actor_id
        self
      end

      def payload
        type, id = key
        { type:, id:, operation:, actor_id: }
      end
    end

    # The per-transaction collection. Not thread-shared: it lives in IsolatedExecutionState.
    class State
      def initialize(owner:)
        @owner = owner
        @entries = {}
        @armed = false
      end

      def owned_by?(other) = @owner.equal?(other)

      delegate :size, to: :@entries

      def merge(entry)
        existing = @entries[entry.key]
        @entries[entry.key] = existing ? existing.merge(entry) : entry
      end

      delegate :delete, to: :@entries

      def arm
        return if @armed

        @armed = true
        ActiveRecord.after_all_transactions_commit { Buffer.flush }
      end

      # One append for the whole transaction, not one per record.
      #
      # `Store::Redis#append` already pipelines every stream in a single call, so appending
      # per-entry meant a transaction touching N records paid N sequential round trips — and
      # `Project#signal_detached_cards` buffers one entry per card, so destroying a project with
      # ten thousand cards paid ten thousand of them, synchronously, after the commit. That is the
      # exact cost Sync::Streams argues against for renames.
      #
      # Entries sharing a stream collapse rather than queue. Ten thousand cards in one
      # organisation all signal `cards:org:X`, and a client refetches everything the moment that
      # head moves, so ten thousand identical signals and one are the same instruction. Last write
      # wins the payload; only `stream` and `head` are read from it.
      def publish
        return if @entries.empty?

        payloads = {}
        @entries.each_value do |entry|
          entry.streams.each { |name| payloads[name] = entry.payload }
        end

        Stream.append(payloads).each do |name, id|
          broadcast(name, payloads[name].merge(stream: name, head: id))
        end
      end

      private

        # This runs after the Postgres commit, so an exception escaping here would report failure
        # on a write that already succeeded — the board would snap a card back to a column the
        # database no longer agrees with. Losing a signal is recoverable (the head id has already
        # advanced, and every channel transmits current heads on subscribe, so the next reconnect
        # catches up); failing a committed write is not.
        #
        # Deliberately broad. The pubsub adapter is swappable and wraps its own failures, so
        # enumerating exception classes here would be a guess that fails open in production.
        # Rails.error keeps it loud to operators while staying invisible to the user.
        def broadcast(name, payload)
          ActionCable.server.broadcast(name, payload)
        rescue StandardError => e
          Rails.error.report(e, handled: true, source: 'sync.buffer.broadcast')
        end
    end
  end
end
