# frozen_string_literal: true

module Sync
  # Who is editing which field right now.
  #
  # The same expiring-set primitive as Presence, one set per card, member `"<field>:<user_id>"`.
  # Claimed on focus, released on blur, and aged out by the score when neither happens — a closed
  # laptop never blurs anything.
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
  # ## Keyed on the person, not the connection
  #
  # Presence keys members by `user_id:connection_id`, because two tabs really are two watchers.
  # A lock is the opposite: opening a second tab must not lock you out of a field you already hold
  # in the first. So the member is the field and the person, and a second claim by the same person
  # is the same claim with a fresher score.
  #
  # ## Why the TTL is short
  #
  # Presence can afford a minute of slack; a stale avatar is harmless. A stale lock is worse than
  # no lock, because it tells someone to wait for an editor who left. Short enough that an
  # abandoned field frees quickly, long enough to survive a missed refresh while someone thinks.
  module Lock
    REFRESH = 10.seconds
    TTL = REFRESH * 3

    class << self
      # Shares Presence's injectable clock. The two are the same statement about time and there is
      # nothing to gain from letting them disagree in a test.
      #
      # Fully qualified, for the reason Sync::Stream documents on its own delegate: `delegate`
      # builds its body by string eval and so has no lexical scope, and inside `class << self` a
      # bare `to: :Presence` resolves against the singleton class and raises at call time.
      delegate :now, to: :'Sync::Presence'

      # Takes, or renews, one person's hold on one field.
      def claim(card_id, field:, user_id:)
        Store.mark(key(card_id), member(field, user_id), at: now, ttl: TTL.to_i)
        nil
      end

      # Gives it back on blur. Everything else relies on ageing out.
      def release(card_id, field:, user_id:)
        Store.forget(key(card_id), member(field, user_id))
        nil
      end

      # `{ field => user_id }` for every field currently held, stale holds dropped as a side effect
      # of the read.
      #
      # One holder per field. The store returns oldest first and `to_h` keeps the LAST of a
      # repeated key, so reversing first makes the *earliest* live holder win — otherwise the
      # warning would flip to whoever focused most recently, and two people arriving together
      # would make it flicker between them.
      def holders(card_id)
        Store.members(key(card_id), since: now - TTL)
             .map { it.split(':', 2) }
             .reverse
             .to_h
      end

      def key(card_id) = "lock:card:#{card_id}"

      private

        # Field names are `[a-z_]`, so `:` cannot appear in the first half and a plain split is
        # unambiguous even though the second half is a UUID.
        def member(field, user_id) = "#{field}:#{user_id}"
    end
  end
end
