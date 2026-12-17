# frozen_string_literal: true

module Sync
  module Store
    # In-process store used by the test suite. Single-process by construction, which is correct
    # for tests and wrong for development — see config/initializers/sync.rb.
    #
    # Id generation deliberately mirrors Redis XADD rather than doing anything simpler, because
    # the client's ordering rules are written against Redis semantics and a store that generated
    # ids differently would let a whole class of ordering bug pass the suite:
    #
    #   * "<milliseconds>-<sequence>", monotonic within a stream
    #   * a second entry in the same millisecond bumps the sequence, it does not stall
    #   * if the clock goes backwards, the top entry's millisecond is reused and the sequence
    #     bumped, so ids never go down
    class Memory
      def initialize
        @mutex = Mutex.new
        @heads = {}
        @entries = Hash.new { |h, k| h[k] = [] }
        @sets = Hash.new { |h, k| h[k] = {} }
        @set_expiry = {}
      end

      def available? = true

      def append(entries, maxlen: 1000)
        return {} if entries.blank?

        @mutex.synchronize do
          entries.to_h do |name, payload|
            id = next_id(name)
            @heads[name] = id
            list = @entries[name]
            list << [id, payload]
            list.shift(list.size - maxlen) if list.size > maxlen
            [name, id]
          end
        end
      end

      def head(names)
        wanted = Array(names)
        return {} if wanted.empty?

        @mutex.synchronize { wanted.index_with { |name| @heads[name] } }
      end

      # --- Expiring sets (field locks) ---------------------------------------------------------
      #
      # A hash of member => score stands in for Redis' sorted set: nothing here needs the ordering
      # that makes it "sorted", only the score, and `members` sorts on the way out.

      def mark(key, member, at: Time.current, ttl: 60)
        @mutex.synchronize do
          expire_set(key)
          @sets[key][member] = at.to_f
          @set_expiry[key] = at.to_f + ttl
        end
        nil
      end

      def members(key, since: nil)
        @mutex.synchronize do
          expire_set(key)
          floor = since&.to_f
          @sets[key]
            .reject { |_member, score| floor && score < floor }
            .sort_by { |_member, score| score }
            .map(&:first)
        end
      end

      def forget(key, member)
        @mutex.synchronize do
          expire_set(key)
          @sets[key].delete(member)
        end
        nil
      end

      def clear!
        @mutex.synchronize do
          @heads.clear
          @entries.clear
          @sets.clear
          @set_expiry.clear
        end
        nil
      end

      private

        # Redis drops the whole key when its TTL passes; without this the memory adapter would
        # keep a room alive forever after its last occupant left, and the two adapters would
        # disagree about the one case the design leans on.
        #
        # Caller holds @mutex.
        def expire_set(key)
          deadline = @set_expiry[key]
          return if deadline.nil? || Time.current.to_f < deadline

          @sets.delete(key)
          @set_expiry.delete(key)
        end

        # Caller holds @mutex.
        def next_id(name)
          now = (Time.now.to_f * 1000).to_i
          previous = @heads[name]
          return "#{now}-0" if previous.nil?

          last_ms, last_seq = previous.split('-').map(&:to_i)
          return "#{now}-0" if now > last_ms

          "#{last_ms}-#{last_seq + 1}"
        end
    end
  end
end
