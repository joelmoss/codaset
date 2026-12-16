# frozen_string_literal: true

class Session < ApplicationRecord
  belongs_to :user

  def self.resume(id)
    policy = PrivateAccess.current
    return if id.blank? || (policy && !policy.enabled?)

    session = find_by(id:)
    session if session && PrivateAccess.allows?(session.user.email_address)
  end
end
