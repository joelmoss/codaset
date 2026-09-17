# frozen_string_literal: true

module Sync
  # Who is editing which field right now.
  #
  # An expiring set per card, member `"<field>:<user_id>"`, scored by last-seen time. Claimed on
  # focus, released on blur, and aged out by the score when neither happens — a closed laptop never
  # blurs anything.
  #
  # ## Advisory, and that is the whole design
  #
  # **The server never rejects a write to a claimed field.** Nothing here is consulted on the write
  # path at all; `ControllerConcerns::FieldLevelWrites` decides what a save touches, exactly as it
  # did before this existed. A lock that could reject would have to be right about a browser that
  # may have been closed for twenty seconds, and being wrong would mean a 422 re-render throwing
  # away what someone typed — a worse outcome than the collision it set out to prevent.
  #
  # So this buys one thing: advance warning. Two people who want the same field still resolve
  # last-write-wins, but they can see it coming instead of discovering it afterwards.
  #
  # ## Keyed on the connection, reported by person
  #
  # The member is `field:user_id:connection_id` and `holders` reports `field => user_id`, which
  # separates two things that look like one.
  #
  # Keying on the person alone was the first attempt, so that a second tab could not lock you out
  # of a field you already held. It cannot anyway — `<sync-locks>` never marks a hold whose holder
  # is you — and it cost something real: two tabs of yours in the same field shared ONE member, so
  # blurring or closing either told everyone else the field was free while the other tab was still
  # in it. The warning came back only on the next refresh, up to a full interval later.
  #
  # Reporting by person is what keeps the display right: three members for one field (your two tabs
  # and somebody else's) still name one holder, and it is the earliest.
  #
  # ## Why the TTL is short
  #
  # A stale lock is worse than no lock, because it tells someone to wait for an editor who left.
  # Short enough that an abandoned field frees quickly, long enough to survive a missed refresh
  # while someone thinks.
  #
  # ## The clock is injectable
  #
  # Every behaviour worth testing here is a statement about time — a hold ageing out, a ghost
  # outliving a restart, a key expiring after the last occupant. Testing those against the real
  # clock means either sleeping through them or not testing them, and "not testing them" is how a
  # TTL bug ships and then only appears on a laptop that slept.
  module Lock
    REFRESH = 10.seconds
    TTL = REFRESH * 3

    class << self
      # Swap in a lambda returning a Time. See the module docs.
      attr_writer :clock

      def clock = @clock ||= -> { Time.current }

      def reset_clock! = @clock = nil

      def now = clock.call

      # Takes, or renews, one connection's hold on one field.
      def claim(card_id, field:, user_id:, connection_id:)
        Store.mark(key(card_id), member(field, user_id, connection_id), at: now, ttl: TTL.to_i)
        nil
      end

      # Gives it back on blur. Releases only this connection's hold, so another tab of the same
      # person keeps theirs. Everything else relies on ageing out.
      def release(card_id, field:, user_id:, connection_id:)
        Store.forget(key(card_id), member(field, user_id, connection_id))
        nil
      end

      # `{ field => user_id }` for every field currently held, stale holds dropped as a side effect
      # of the read.
      #
      # One holder per field, named by person rather than by connection. The store returns oldest
      # first and `to_h` keeps the LAST of a repeated key, so reversing first makes the *earliest*
      # live holder win — otherwise the warning would flip to whoever focused most recently, and
      # two people arriving together would make it flicker between them.
      def holders(card_id)
        Store.members(key(card_id), since: now - TTL)
             .map { it.split(':', 3).first(2) }
             .reverse
             .to_h
      end

      def key(card_id) = "lock:card:#{card_id}"

      private

        # Field names are `[a-z_]` and both ids are UUIDs, so `:` appears nowhere inside a part and
        # the split is unambiguous.
        def member(field, user_id, connection_id) = "#{field}:#{user_id}:#{connection_id}"
    end
  end
end
