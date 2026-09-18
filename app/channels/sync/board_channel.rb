# frozen_string_literal: true

module Sync
  # The Kanban board's channel.
  #
  # **It takes no stream parameters.** The client asks to be connected; the server answers with
  # exactly the streams this user's memberships entitle them to. That makes stream authorisation
  # unforgeable by construction rather than by validation, and it is re-derived on every reconnect,
  # so losing a membership takes effect on the next connection instead of whenever a signed token
  # would have expired.
  #
  # Signed stream names — the Turbo approach — were rejected for that second reason: a signed name
  # is a bearer capability with no revocation, and these carry other people's work.
  #
  # The board is not project-scoped (CardsController#collection is Card.visible_to), so a viewer
  # depends on every organisation they belong to, their personal one included. A viewer in two orgs
  # listening to only one would see silence from the other, and silence is indistinguishable from
  # "nothing happened".
  class BoardChannel < ApplicationCable::Channel
    def subscribed
      names = Streams.for_user(current_user)
      names.each { |name| stream_from name }

      # The heads as of subscribe time, so a client that missed a signal while disconnected can
      # tell immediately rather than waiting for the next write to reveal it.
      transmit({ type: 'heads', heads: Stream.head(names) })
    end
  end
end
