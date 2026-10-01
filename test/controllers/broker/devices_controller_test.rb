# frozen_string_literal: true

require 'test_helper'

module Broker
  class DevicesControllerTest < ActionDispatch::IntegrationTest
    NIGHTLY = 'Workroom/2.1.0 (nightly; build 4321)'

    setup do
      @user = users(:one)
      @verifier = SecureRandom.urlsafe_base64(48)
      challenge = Base64.urlsafe_encode64(OpenSSL::Digest.digest('SHA256', @verifier),
                                          padding: false)
      @attempt = SignInAttempt.create!(user: @user, login: 'octo', nonce: 'browser-nonce')
      @code = LoopbackCode.issue!(user_id: @user.id, login: 'octo', code_challenge: challenge,
                                  attempt_id: @attempt.id, device_name: 'Joel’s MacBook Pro')
      @key = broker_key
    end

    def redeem(code: @code, verifier: @verifier, key: @key)
      broker_request(:post, '/broker/devices', key:, params: { code:, code_verifier: verifier })
    end

    test 'redeeming the loopback code registers the signing key as a device' do
      redeem

      assert_response :created
      device = Device.find(response.parsed_body['device_id'])

      assert_equal [@user, 'Joel’s MacBook Pro'], [device.user, device.name]
      assert_equal Proof.thumbprint(broker_jwk(@key)), device.jwk_thumbprint
      assert_predicate SignInAttempt.find(@attempt.id), :redeemed?
    end

    test 'a code works once' do
      redeem
      redeem(key: broker_key)

      assert_response :unauthorized
      assert_equal 'invalid_code', response.parsed_body['error']
    end

    test 'a code older than 60 seconds is refused' do
      travel 61.seconds do
        redeem
      end

      assert_response :unauthorized
    end

    test 'a wrong PKCE verifier is refused and fails the attempt' do
      redeem(verifier: SecureRandom.urlsafe_base64(48))

      assert_response :unauthorized
      assert_equal 0, Device.count
      assert_predicate SignInAttempt.find(@attempt.id), :failed?
    end

    test 'complete marks the attempt completed; a later failure cannot undo it' do
      redeem
      broker_request(:post, "/broker/sign-in-attempts/#{@attempt.id}/complete", key: @key)

      assert_response :success
      attempt = SignInAttempt.find(@attempt.id)

      assert_predicate attempt, :completed?
      assert_nil attempt.fail!(:expired)
      assert_predicate SignInAttempt.find(@attempt.id), :completed?
    end

    test 'the device records the build that registered it, and follows it through an update' do
      broker_request(:post, '/broker/devices', key: @key,
                                               params: { code: @code, code_verifier: @verifier },
                                               headers: { 'User-Agent' => NIGHTLY })
      device = Device.find(response.parsed_body['device_id'])

      assert_equal NIGHTLY, device.client
      assert_equal NIGHTLY, BrokerEvent.find_by(action: 'device.registered').metadata['client']

      updated = 'Workroom/2.2.0 (nightly; build 4400)'
      broker_request(:post, "/broker/sign-in-attempts/#{@attempt.id}/complete",
                     key: @key, headers: { 'User-Agent' => updated })

      assert_response :success
      assert_equal updated, device.reload.client
    end

    test 'a request without a User-Agent keeps the build already recorded' do
      broker_request(:post, '/broker/devices', key: @key,
                                               params: { code: @code, code_verifier: @verifier },
                                               headers: { 'User-Agent' => NIGHTLY })
      device = Device.find(response.parsed_body['device_id'])
      device.update!(last_used_at: 1.hour.ago)

      broker_request(:post, "/broker/sign-in-attempts/#{@attempt.id}/complete",
                     key: @key, headers: { 'User-Agent' => '' })

      assert_response :success
      device.reload

      assert_equal NIGHTLY, device.client
      assert_operator device.last_used_at, :>, 1.minute.ago
    end

    test "complete refuses another user's attempt" do
      other = SignInAttempt.create!(user: users(:two), login: 'x', nonce: 'n')
      redeem
      broker_request(:post, "/broker/sign-in-attempts/#{other.id}/complete", key: @key)

      assert_response :not_found
    end
  end
end
