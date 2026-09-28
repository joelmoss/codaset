# frozen_string_literal: true

module Broker
  # The one-time code the broker hands a Mac through its loopback redirect (eng D6): valid for 60
  # seconds and once only, and bound to the PKCE challenge the Mac sent when it opened the browser.
  # Redeeming it proves the Mac holds the matching verifier, and registers the key that signed the
  # redemption as a new device.
  class LoopbackCode
    TTL = 60.seconds

    Payload = Data.define(:user_id, :login, :code_challenge, :attempt_id, :device_name)

    def self.issue!(user_id:, login:, code_challenge:, attempt_id:, device_name:)
      code = SecureRandom.urlsafe_base64(32)
      payload = { user_id:, login:, code_challenge:, attempt_id:, device_name: }
      Broker.cache.write(key(code), payload, expires_in: TTL)
      code
    end

    # Takes the code once. Returns its payload, or nil if it is unknown, expired or already used.
    # The "used" marker is written with unless_exist, so two concurrent redemptions cannot both win.
    def self.take(code)
      return if code.blank?

      data = Broker.cache.read(key(code))
      return if data.nil?
      return if !Broker.cache.write("#{key(code)}:used", true, expires_in: TTL, unless_exist: true)

      Broker.cache.delete(key(code))
      Payload.new(**data.symbolize_keys)
    end

    # RFC 7636 S256: BASE64URL(SHA256(verifier)) == challenge, in constant time.
    def self.verifier_matches?(verifier, challenge)
      return false if verifier.blank? || challenge.blank?

      computed = Base64.urlsafe_encode64(OpenSSL::Digest.digest('SHA256', verifier.to_s),
                                         padding: false)
      ActiveSupport::SecurityUtils.secure_compare(computed, challenge.to_s)
    end

    def self.key(code) = "broker:loopback:#{OpenSSL::Digest.hexdigest('SHA256', code.to_s)}"
  end
end
