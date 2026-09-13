# frozen_string_literal: true

module Sync
  # Folds presence into the sync channels rather than giving it one of its own.
  #
  # The heartbeat is Action Cable's `periodically`, not a client timer. It needs no client code,
  # cannot be forged by one, and stops the instant the connection dies — a client-driven heartbeat
  # can only ever be a claim, and a dead browser stops making it at a time nobody controls.
  #
  # ## The one deliberate exception to "broadcast signals, not HTML"
  #
  # Everything else here broadcasts "stream X moved to id Y" and lets each client refetch its own
  # render. Presence cannot: it changes on every tab open, close, sleep and wake, so routing it
  # through the signal path would make one person opening a tab trigger a full board refetch in
  # every other browser on it. Instead presence broadcasts a small pre-rendered avatar stack.
  #
  # That is only safe because the fragment is viewer-*independent*. It marks the viewer with
  # `data-user-id` and leaves the styling to CSS, so one render serves every subscriber. The moment
  # a fragment would render differently per viewer — a name, a permission, a CSRF token — it goes
  # back on the signal path. Components::Sync::Presence::Stack carries that constraint in its docs.
  #
  #                         ┌─────────────────────────────────────────┐
  #   subscribe ──▶ heartbeat│ sorted set, score = last seen           │
  #                          │                                         │
  #   every 20s ──▶ heartbeat│  alice:conn-1   12:00:00                │──▶ distinct
  #                          │  alice:conn-2   12:00:03                │    user ids
  #   unsubscribe ──▶ leave  │  bob:conn-9     11:58:41  ← ages out    │        │
  #                          └─────────────────────────────────────────┘        ▼
  #   killed browser ──▶ (nothing)                                        changed? broadcast
  #        ages out on the next read                                      the avatar stack
  #
  # The bottom-left arrow is the one that matters: a killed browser, a dropped network and a
  # crashed server all take that path, and none of them can be made to announce themselves. The
  # score is what makes "we were never told" and "they left" the same case.
  #
  # ## Only when the set of people changes
  #
  # A beat every 20 seconds per connection, broadcast unconditionally, would mean a room of ten
  # people re-rendering ten avatar stacks every 20 seconds to say nothing had happened. The roster
  # is de-duplicated by user, so it only moves when somebody actually arrives or leaves.
  module PresenceTracking
    extend ActiveSupport::Concern

    included do
      periodically :beat_presence, every: Presence::HEARTBEAT
    end

    private

      # Call from `subscribed`, after the room is known.
      def track_presence(room)
        @presence_room = room
        Presence.heartbeat(room, user_id: current_user.id, connection_id: presence_connection_id)
        broadcast_presence(force: true)
      end

      # Action Cable calls `unsubscribed` on a clean disconnect, which is most of them: a closed
      # tab, a navigation, an explicit unsubscribe. The untidy ones — a killed browser, a dropped
      # network, a crashed server — never get here at all, and are what the TTL is for.
      def unsubscribed
        return if @presence_room.nil?

        Presence.leave(@presence_room, user_id: current_user.id,
                                       connection_id: presence_connection_id)
        broadcast_presence(force: true)
      end

      # Re-checks access on every beat, not just at subscribe. Access is taken away mid-session all
      # the time — a membership revoked, a card moved to another organisation — and a socket opened
      # while it was still valid keeps working until the tab closes.
      #
      # The data channels survive that safely: a stale subscription only ever yields stream ids,
      # and the refetch those trigger re-authorizes and comes back 'gone'. Presence has no such
      # path. It *pushes* a rendered roster, and that roster carries every member's email address
      # in a title attribute, so a connection nobody has re-checked keeps receiving colleagues'
      # addresses. It has to ask again.
      #
      # `permitted_room?` comes from the including channel, which is where the domain knowledge
      # lives. There is deliberately no default: a presence concern that fails open is worse than
      # one that fails to load.
      def beat_presence
        return if @presence_room.nil?

        # Runs `unsubscribed` below, which leaves the room and re-broadcasts without us, then stops
        # the stream. One exit for "gone" whatever the reason.
        return unsubscribe_from_channel if !permitted_room?(@presence_room)

        Presence.heartbeat(@presence_room, user_id: current_user.id,
                                           connection_id: presence_connection_id)
        broadcast_presence
      end

      def broadcast_presence(force: false)
        user_ids = Presence.user_ids(@presence_room)
        return if !force && user_ids == @presence_user_ids

        # Ordered to match the roster, which is ordered by last beat, so the stack does not
        # reshuffle itself for no reason.
        users = ::User.where(id: user_ids).index_by(&:id).values_at(*user_ids).compact
        ActionCable.server.broadcast(
          presence_stream_name(@presence_room),
          { type: 'presence', html: Components::Sync::Presence::Stack.new(users:).call }
        )

        # Recorded as sent only once it has been. Assigning before the render meant a rescued
        # failure still counted as delivered, and the next beat — comparing equal, seeing no change
        # — sent nothing. One transient error and the stack stays wrong until somebody else happens
        # to arrive or leave.
        @presence_user_ids = user_ids
      rescue StandardError => e
        # Presence is decoration. It must never take the sync channel down with it, and the sync
        # channel is what makes the page correct.
        Rails.error.report(e, handled: true, source: 'sync.presence.broadcast')
      end

      # A stream of its own, so a presence change never looks like a data signal to the sequencer.
      def presence_stream_name(room) = "presence:#{room}"

      # Distinct per connection, which is what makes several tabs several members. Action Cable's
      # own identifier is unique per subscription and stable for its lifetime.
      def presence_connection_id = @presence_connection_id ||= SecureRandom.uuid
  end
end
