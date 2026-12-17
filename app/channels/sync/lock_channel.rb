# frozen_string_literal: true

module Sync
  # Soft locks for one card's fields.
  #
  # A channel of its own rather than a message type on an existing one, for two reasons. The data
  # channels carry signals and the sequencer would have to learn to ignore something; and leader
  # election is keyed on subscription params, so two elements sharing a channel in one tab would
  # share an election and one of them would go quiet.
  #
  # ## Nothing here can reject a write
  #
  # See Sync::Lock. The lock is advisory by construction — no controller consults it — so the worst
  # a forged or stale claim can do is tell somebody a field is busy when it is not. That bounds
  # what this channel has to defend against: the room is checked so you cannot watch a card you
  # cannot open, and the holder is `current_user` so you cannot claim on anybody else's behalf.
  class LockChannel < ApplicationCable::Channel
    # Claims carry a field name, and the only fields worth locking are the ones a person edits.
    # An allowlist rather than a format check: an unknown name would claim a lock nothing ever
    # releases, and the set is small and known.
    #
    # The card form's fields plus `state`. The show page owns two fields the form never renders —
    # `state` and `outcome_id` — and `state` is the only one of them worth a lock, because the
    # outcome is set by a single click rather than held open while somebody types.
    # It is named here rather than added to Card::EDITABLE_ATTRIBUTES, where it would reach the
    # form's baseline and silently drop Advance and Pause posts. Strings, because a claim arrives
    # off the wire as one.
    FIELDS = [*::Card::EDITABLE_ATTRIBUTES, :state].map(&:to_s).freeze

    def subscribed
      card = visible_cards.find_by(id: params[:card_id])
      return reject if card.nil?

      @card_id = card.id
      stream_from(stream_name(@card_id), coder: ActiveSupport::JSON) { relay(it) }
      broadcast_holders
    end

    def unsubscribed
      return if @card_id.nil?

      # Every field this connection was holding, not just the focused one. A closed tab blurs
      # nothing, and waiting a full TTL to release what we already know is gone is the difference
      # between "Alex is editing this" meaning something and meaning nothing.
      @held.to_a.each { Lock.release(@card_id, field: it, **holder) }
      broadcast_holders
    end

    def claim(data)
      field = permitted_field(data)
      return if field.nil?

      held << field
      Lock.claim(@card_id, field:, **holder)
      broadcast_holders
    end

    def release(data)
      field = permitted_field(data)
      return if field.nil?

      held.delete(field)
      Lock.release(@card_id, field:, **holder)
      broadcast_holders
    end

    private

      # Stream callbacks run outside the channel's maintenance gate. Skip during replacement:
      # the visibility check would wait behind TRUNCATE, holding a cable worker and a connection.
      def relay(signal)
        Dogfood::Maintenance.with_access do |admitted|
          transmit signal if admitted && visible_cards.exists?(id: @card_id)
        end
      end

      def held = @held ||= Set.new

      def visible_cards = ::Card.visible_to(current_user)

      # Identifies this connection's holds, so a second tab of the same person releasing a field
      # does not release theirs. Distinct per subscription.
      def holder = { user_id: current_user.id, connection_id: }

      def connection_id = @connection_id ||= SecureRandom.uuid

      # Access is re-checked here, not just at subscribe. It is taken away mid-session all the
      # time — a membership revoked, a card moved to another organisation — and a socket opened
      # while it was still valid keeps working until the tab closes. Without this, a revoked
      # connection can go on marking every field of a card it cannot open as busy, and
      # `<sync-locks>` re-claims every ten seconds, so it would hold them indefinitely. Advisory
      # locks make that griefing rather than a write, which is why one indexed lookup on the
      # claim path is the whole fix and no periodic sweep is needed.
      def permitted_field(data)
        return nil if @card_id.nil?
        return nil if !visible_cards.exists?(id: @card_id)

        data['field'].presence_in(FIELDS)
      end

      # The holders map is viewer-independent — field to user id, no names, no permissions — so one
      # broadcast serves every subscriber, which is what lets it travel as HTML at all. Marking
      # which one is you is the client's job, off the `current-user-id` meta tag.
      def broadcast_holders
        ActionCable.server.broadcast(
          stream_name(@card_id), { type: 'locks', fields: Lock.holders(@card_id) }
        )
      rescue StandardError => e
        # A lock is advance warning, nothing more. It must never take down the card page.
        Rails.error.report(e, handled: true, source: 'sync.lock.broadcast')
      end

      def stream_name(card_id) = "locks:card:#{card_id}"
  end
end
