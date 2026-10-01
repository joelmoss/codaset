# frozen_string_literal: true

require 'test_helper'

module Broker
  class ProofTest < ActiveSupport::TestCase
    URL = 'https://codaset.dev/broker/tokens'

    setup { @key = broker_key }

    def verify(token, method: 'POST', url: URL, now: Time.current, cache: Broker.cache)
      Proof.verify!(token, method:, url:, now:, cache:)
    end

    test 'a valid proof yields the key and its thumbprint' do
      proof = verify(broker_proof(@key, method: 'POST', url: URL))

      assert_equal Proof.thumbprint(broker_jwk(@key)), proof.thumbprint
      assert_equal 'EC', proof.jwk['kty']
    end

    test 'the thumbprint is RFC 7638 over crv, kty, x and y' do
      jwk = { kty: 'EC', crv: 'P-256', x: 'abc', y: 'def', use: 'sig' }
      expected = Base64.urlsafe_encode64(
        OpenSSL::Digest.digest('SHA256', '{"crv":"P-256","kty":"EC","x":"abc","y":"def"}'),
        padding: false
      )

      assert_equal expected, Proof.thumbprint(jwk)
    end

    test 'refuses alg none and HS256' do
      none = JWT.encode({ htm: 'POST', htu: URL, iat: Time.current.to_i, jti: 'a' * 16 }, nil,
                        'none', { typ: 'dpop+jwt', jwk: broker_jwk(@key) })
      hs = JWT.encode({ htm: 'POST', htu: URL, iat: Time.current.to_i, jti: 'a' * 16 }, 'secret',
                      'HS256', { typ: 'dpop+jwt', jwk: broker_jwk(@key) })

      assert_raises(Proof::Invalid) { verify(none) }
      assert_raises(Proof::Invalid) { verify(hs) }
    end

    test 'refuses the wrong typ' do
      assert_raises(Proof::Invalid) do
        verify(broker_proof(@key, method: 'POST', url: URL, header: { typ: 'JWT' }))
      end
    end

    test 'refuses a jwk carrying a private key' do
      jwk = broker_jwk(@key).merge(d: 'secret')

      assert_raises(Proof::Invalid) do
        verify(broker_proof(@key, method: 'POST', url: URL, header: { jwk: }))
      end
    end

    test 'refuses a signature from a different key than the jwk' do
      other = broker_key

      assert_raises(Proof::Invalid) do
        verify(broker_proof(other, method: 'POST', url: URL, header: { jwk: broker_jwk(@key) }))
      end
    end

    test 'refuses a mismatched method or URL' do
      assert_raises(Proof::Invalid) { verify(broker_proof(@key, method: 'GET', url: URL)) }
      assert_raises(Proof::Invalid) do
        verify(broker_proof(@key, method: 'POST', url: "#{URL}?x=1"))
      end
    end

    test 'refuses an iat outside 60 seconds either way' do
      assert_raises(Proof::Stale) do
        verify(broker_proof(@key, method: 'POST', url: URL, iat: 61.seconds.ago.to_i))
      end
      assert_raises(Proof::Stale) do
        verify(broker_proof(@key, method: 'POST', url: URL, iat: 61.seconds.from_now.to_i))
      end
    end

    test 'refuses a replayed jti, even 100 seconds later' do
      token = broker_proof(@key, method: 'POST', url: URL, iat: Time.current.to_i + 50)
      verify(token)

      assert_raises(Proof::Replayed) { verify(token, now: 100.seconds.from_now) }
    end

    test 'the same jti under a different key is not a replay' do
      jti = SecureRandom.hex(16)
      verify(broker_proof(@key, method: 'POST', url: URL, jti:))

      assert verify(broker_proof(broker_key, method: 'POST', url: URL, jti:))
    end

    test 'refuses a jti outside printable ASCII, rather than blaming the replay store' do
      token = broker_proof(@key, method: 'POST', url: URL, jti: "#{'a' * 16}\u0000")

      assert_raises(Proof::Invalid) { verify(token) }
    end

    test 'a failing replay store fails closed' do
      broken = Object.new
      def broken.write(*, **) = raise(IOError, 'down')

      assert_raises(Proof::StoreUnavailable) do
        verify(broker_proof(@key, method: 'POST', url: URL), cache: broken)
      end
    end
  end
end
