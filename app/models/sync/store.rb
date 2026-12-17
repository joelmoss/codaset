# frozen_string_literal: true

module Sync
  # Facade over the ephemeral store that backs sync. Picks an adapter from
  # `config.x.sync.store` and hands every call to it.
  #
  # Two adapters, one contract (see test/models/sync/store_contract.rb, which runs the same
  # assertions against both):
  #
  #   append(entries, maxlen:) => { stream_name => id }   # or {} when the store is unreachable
  #   head(names)              => { stream_name => id }   # missing/unknown streams map to nil
  #   available?               => true/false
  #
  # Plus a second, unrelated shape for field locks — a set whose members expire:
  #
  #   mark(key, member, at:, ttl:)   => nil                # a command, not a query
  #   members(key, since:)           => [member, …]        # fresher than `since`, sorted
  #   forget(key, member)            => nil
  #
  # It is a sorted set scored by last-seen time, and everything awkward about locks falls out
  # of that one choice. Several tabs are several members grouped by user at display time. A hard
  # disconnect never fires `unsubscribed`, and ages out. A server restart leaves ghosts, and they
  # age out too while live tabs re-register on their next heartbeat. When the last tab leaves
  # there is nobody to sweep the key, so the key's own expiry collects it.
  #
  # Ids are Redis stream ids — "<milliseconds>-<sequence>" — and are monotonic *within* a stream.
  # They are opaque to callers: compare them for equality, never with String#<=>,
  # which orders "…-10" before "…-2".
  #
  # **Every method degrades rather than raises**, except `clear!` (=> nil), which only an operator
  # calls and which raises when the store is down. A store that is down costs live updates and
  # nothing else: writes still commit, pages still render. See Sync::Store::Redis for why.
  module Store
    class << self
      def current
        @current ||= build
      end

      delegate :append, :head, :mark, :members, :forget, :available?, :clear!, to: :current

      private

        def build
          adapter = Rails.application.config.x.sync.adapter
          case adapter
          when :memory then Memory.new
          when :redis then Redis.new
          else raise ArgumentError, "unknown sync adapter: #{adapter.inspect}"
          end
        end
    end
  end
end
