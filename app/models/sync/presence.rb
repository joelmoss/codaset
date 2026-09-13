# frozen_string_literal: true

module Sync
  # Who is looking at this right now.
  #
  # One expiring set per room, member `"<user_id>:<connection_id>"`, scored by last-seen time. Every
  # awkward case falls out of that one choice rather than needing its own mechanism:
  #
  #   several tabs      several members, grouped by user at display time
  #   hard disconnect   never fires `unsubscribed`; ages out within one TTL
  #   server restart    leaves ghosts; they age out while live tabs re-register on the next beat
  #   last tab leaves   nobody left to sweep, so the key's own expiry collects it
  #
  # `TTL` has to be comfortably more than the heartbeat or a live tab ages out between beats and
  # flickers. Three beats of slack is enough to survive one dropped beat and a slow one.
  #
  # ## The clock is injectable
  #
  # Every behaviour worth testing here is a statement about time — a member ageing out, a ghost
  # outliving a restart, a key expiring after the last occupant. Testing those against the real
  # clock means either sleeping through them or not testing them, and "not testing them" is how a
  # TTL bug ships and then only appears on a laptop that slept.
  module Presence
    HEARTBEAT = 20.seconds
    TTL = HEARTBEAT * 3

    class << self
      # Swap in a lambda returning a Time. See the module docs.
      attr_writer :clock

      def clock = @clock ||= -> { Time.current }

      def reset_clock! = @clock = nil

      def now = clock.call

      # Records that this connection is still watching. Called on subscribe and on every beat.
      def heartbeat(room, user_id:, connection_id:)
        Store.mark(key(room), member(user_id, connection_id), at: now, ttl: TTL.to_i)
        nil
      end

      # Drops one connection immediately, for the cases where we get told: an explicit
      # unsubscribe, or a tab closing. Everything else relies on ageing out.
      def leave(room, user_id:, connection_id:)
        Store.forget(key(room), member(user_id, connection_id))
        nil
      end

      # The distinct user ids currently present, oldest arrival first, with stale connections
      # dropped as a side effect of the read.
      #
      # Distinct because the roster is a list of *people*, not sockets: someone with the board open
      # in three tabs is one avatar, and them closing two of them is not an event anybody wants to
      # see.
      def user_ids(room)
        Store.members(key(room), since: now - TTL).map { |member| member.split(':').first }.uniq
      end

      # Every connection, for tests and diagnostics. The roster above is what the UI uses.
      def connections(room) = Store.members(key(room), since: now - TTL)

      def key(room) = "presence:#{room}"

      private

        # `:` is safe as a separator: both halves are UUIDs.
        def member(user_id, connection_id) = "#{user_id}:#{connection_id}"
    end
  end
end
