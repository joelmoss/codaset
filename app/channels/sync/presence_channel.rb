# frozen_string_literal: true

module Sync
  # Presence for one room, on a channel of its own.
  #
  # Separate from the data channels for one reason: a presence broadcast is HTML, and the sync
  # channels carry signals. Mixing them would mean the sequencer had to inspect every message to
  # decide whether it was about data, and "is this message for me" is exactly the kind of question
  # that gets answered wrongly once and then silently for months.
  #
  # The room is checked, not trusted. A client naming `cards:org:<someone else's org>` would
  # otherwise learn who is on that board — a small leak, but a real one, and the check costs a set
  # membership test against streams the viewer already has.
  class PresenceChannel < ApplicationCable::Channel
    include PresenceTracking

    def subscribed
      room = params[:room].to_s
      return reject if !permitted_room?(room)

      stream_from presence_stream_name(room)
      track_presence(room)
    end

    private

      # The same names the data channels derive, so presence can never reach a room whose cards the
      # viewer could not already open.
      def permitted_room?(room)
        return true if Streams.for_user(current_user).include?(room)
        return false if !room.start_with?('card:')

        ::Card.visible_to(current_user).exists?(id: room.delete_prefix('card:'))
      end
  end
end
