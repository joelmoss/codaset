# frozen_string_literal: true

module ApplicationCable
  class Connection < ActionCable::Connection::Base
    # The session as well as the user: channels have to restore Current.session before touching
    # Card.visible_to or saving anything, because Card's tenant validation short-circuits when
    # Current.user is nil and its audit trail records actor_id: nil. ApplicationCable::Channel
    # does the restoring; this is where the value comes from.
    identified_by :current_user, :current_session

    # Refused only for now: the replacement may roll back, and a committed one disconnects its
    # own sessions. Unlike an unauthorized refusal, the client keeps retrying.
    class Unavailable < StandardError; end

    def connect
      Dogfood::Maintenance.with_access do |admitted|
        raise Unavailable if !admitted

        reject_unauthorized_connection if !set_current_user
      end
    end

    private

      def handle_open
        super
      rescue Unavailable
        reason = ActionCable::INTERNAL[:disconnect_reasons][:server_restart]
        close(reason:, reconnect: true) if websocket.alive?
      end

      def set_current_user
        if (session = Session.resume(cookies.signed[:session_id]))
          self.current_session = session
          self.current_user = session.user
        end
      end
  end
end
