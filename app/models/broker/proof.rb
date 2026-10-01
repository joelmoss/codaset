# frozen_string_literal: true

module Broker
  # Verifies the proof a Mac or a remote workroom's agent sends with every broker request.
  #
  # A proof is a DPoP-shaped JWT (RFC 9449) signed with the caller's own P-256 key (eng D4):
  #
  #   header  { typ: "dpop+jwt", alg: "ES256", jwk: <the caller's public key> }
  #   payload { htm: "POST", htu: "https://codaset.dev/broker/tokens", iat: <unix>, jti: <random> }
  #
  # The key's RFC 7638 thumbprint is the caller's identity: a registered Mac (`Device`) or an
  # enrolled agent (`WorkroomGrant#agent_jwk_thumbprint`). Registration requests (redeeming a
  # sign-in code, enrolling an agent) prove possession of a key that is not registered yet.
  #
  # Replay protection (eng D5, D24): `iat` must be within 60 s of now, and each `jti` is remembered
  # per key for 125 s, which covers a proof issued up to 60 s in the future and replayed up to 60 s
  # after that. A replay store that cannot answer fails closed.
  class Proof
    TYP = 'dpop+jwt'
    ALGORITHM = 'ES256'
    WINDOW = 60.seconds
    REPLAY_TTL = 125.seconds
    JTI_LENGTH = (16..128)
    # Printable ASCII: a NUL cannot reach the replay store's key, where it would read as an outage.
    JTI_CHARS = /\A[\x21-\x7e]+\z/

    class Invalid < StandardError; end
    class Stale < Invalid; end
    class Replayed < Invalid; end
    class StoreUnavailable < StandardError; end

    attr_reader :jwk, :thumbprint, :claims

    # RFC 7638: SHA-256 over the required EC members, sorted, without whitespace.
    def self.thumbprint(jwk)
      jwk = jwk.to_h.stringify_keys
      canonical = { crv: jwk['crv'], kty: jwk['kty'], x: jwk['x'], y: jwk['y'] }.to_json
      Base64.urlsafe_encode64(OpenSSL::Digest::SHA256.digest(canonical), padding: false)
    end

    def self.verify!(token, method:, url:, now: Time.current, cache: Broker.cache)
      new(token).tap { it.verify!(method:, url:, now:, cache:) }
    end

    def initialize(token)
      @token = token.to_s
    end

    def verify!(method:, url:, now:, cache:)
      header = unverified_header
      @jwk = public_jwk(header)
      @claims = verified_claims
      check_request!(method, url)
      check_time!(now)
      @thumbprint = self.class.thumbprint(@jwk)
      remember_jti!(cache)
      self
    end

    private

      def unverified_header
        _, header = JWT.decode(@token, nil, false)
        if header['typ'] != TYP || header['alg'] != ALGORITHM
          raise Invalid, 'proof must be a dpop+jwt signed with ES256'
        end

        header
      rescue JWT::DecodeError
        raise Invalid, 'proof is not a JWT'
      end

      def public_jwk(header)
        jwk = header['jwk']
        valid = jwk.is_a?(Hash) && jwk['kty'] == 'EC' && jwk['crv'] == 'P-256' &&
                jwk['x'].present? && jwk['y'].present? && !jwk.key?('d')
        raise Invalid, 'proof must carry a public P-256 jwk' if !valid

        jwk.slice('kty', 'crv', 'x', 'y')
      end

      def verified_claims
        key = JWT::JWK.import(@jwk).verify_key
        payload, = JWT.decode(@token, key, true, algorithm: ALGORITHM)
        payload
      rescue JWT::DecodeError, OpenSSL::PKey::PKeyError, ArgumentError
        raise Invalid, 'proof signature does not verify'
      end

      def check_request!(method, url)
        raise Invalid, 'htm does not match' if @claims['htm'] != method.to_s.upcase
        raise Invalid, 'htu does not match' if @claims['htu'] != url

        jti = @claims['jti']
        valid_jti = jti.is_a?(String) && JTI_LENGTH.include?(jti.length) && jti.match?(JTI_CHARS)
        raise Invalid, 'jti is missing or malformed' if !valid_jti
      end

      def check_time!(now)
        iat = @claims['iat']
        raise Invalid, 'iat is missing' if !iat.is_a?(Integer)
        raise Stale, 'proof iat is outside the 60 s window' if (now.to_i - iat).abs > WINDOW
      end

      def remember_jti!(cache)
        stored = Broker.write_once("broker:jti:#{@thumbprint}:#{@claims['jti']}",
                                   expires_in: REPLAY_TTL, cache:)
        raise Replayed, 'proof jti was already used' if !stored
      rescue Replayed
        raise
      rescue StandardError => e
        raise StoreUnavailable, "replay store unavailable: #{e.class}"
      end
  end
end
