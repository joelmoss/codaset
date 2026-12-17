# frozen_string_literal: true

class Session < ApplicationRecord
  belongs_to :user

  # Delete first, then disconnect. A deleted session cannot resume, so a lost disconnect only
  # leaves an open socket that the next reconnect refuses, while signing out still works.
  after_destroy_commit :disconnect_clients, if: -> { PrivateAccess.current }

  def self.resume(id)
    policy = PrivateAccess.current
    return if id.blank? || (policy && !policy.enabled?)

    session = find_by(id:)
    session if session && PrivateAccess.allows?(session.user.email_address)
  end

  # Best effort: an unreachable pubsub is reported to operators rather than raised, because the
  # caller's deletion or policy change has already been committed.
  def disconnect_clients
    disconnect_clients!
  rescue StandardError => e
    Rails.logger.error("Could not disconnect session #{id}: #{e.class}: #{e.message}")
    Rails.error.report(e, handled: true, source: 'session.disconnect')
  end

  # Raises when the disconnect cannot be published, for a caller that must count failures.
  def disconnect_clients!
    ActionCable.server.remote_connections.where(current_user: user, current_session: self)
               .disconnect(reconnect: false)
  end
end
