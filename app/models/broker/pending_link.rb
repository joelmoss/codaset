# frozen_string_literal: true

module Broker
  # A GitHub sign-in waiting for its account-link code (eng D8): the GitHub account's verified
  # email already belongs to a Codaset user, so the broker emails that address a code and links
  # the accounts only once it comes back. GitHub never re-verifies an address, so a stale one must
  # not be enough to take an account over.
  #
  # Holds the GitHub token pair until then, so it is encrypted before it reaches the cache, and it
  # lives no longer than the emailed code (OneTimePasscode::EXPIRES_IN).
  class PendingLink
    TTL = OneTimePasscode::EXPIRES_IN
    SALT = 'workroom-broker-pending-link'

    attr_reader :id, :data

    def self.create!(**data)
      new(SecureRandom.urlsafe_base64(16), data).tap(&:save!)
    end

    def self.find(id)
      return if id.blank?

      sealed = Broker.cache.read(key(id))
      return if sealed.nil?

      data = encryptor.decrypt_and_verify(sealed, purpose: :workroom_pending_link)
      new(id, JSON.parse(data, symbolize_names: true)) if data
    rescue ActiveSupport::MessageEncryptor::InvalidMessage
      nil
    end

    def self.key(id) = "broker:pending_link:#{id}"

    def self.encryptor
      secret = Rails.application.key_generator.generate_key(SALT, 32)
      ActiveSupport::MessageEncryptor.new(secret, cipher: 'aes-256-gcm')
    end

    def initialize(id, data)
      @id = id
      @data = data
    end

    delegate :[], to: :data

    def update!(**changes)
      @data = data.merge(changes)
      save!
    end

    def save!
      sealed = self.class.encryptor.encrypt_and_sign(data.to_json, purpose: :workroom_pending_link,
                                                                   expires_in: TTL)
      Broker.cache.write(self.class.key(id), sealed, expires_in: TTL)
    end

    def destroy! = Broker.cache.delete(self.class.key(id))
  end
end
