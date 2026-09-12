# frozen_string_literal: true

module ApplicationCable
  class Connection < ActionCable::Connection::Base
    # The session as well as the user: channels have to restore Current.session before touching
    # Card.visible_to or saving anything, because Card's tenant validation short-circuits when
    # Current.user is nil and its audit trail records actor_id: nil. ApplicationCable::Channel
    # does the restoring; this is where the value comes from.
    identified_by :current_user, :current_session

    def connect
      set_current_user || reject_unauthorized_connection
    end

    private

      def set_current_user
        if (session = Session.find_by(id: cookies.signed[:session_id]))
          self.current_session = session
          self.current_user = session.user
        end
      end
  end
end
