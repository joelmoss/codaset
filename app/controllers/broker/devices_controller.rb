# frozen_string_literal: true

module Broker
  # A Mac finishing its sign-in (eng D6, R35, R37).
  #
  # `create` redeems the one-time code the Mac received on its loopback redirect: the request is
  # signed with the Mac's new key, carries the PKCE verifier, and registers that key as a device.
  # `complete` is the Mac's acknowledgement, sent with the new key once it has stored its
  # credentials; only then does the browser's result page say "Workroom is signed in".
  class DevicesController < BaseController
    rate_limit to: 10, within: 1.minute, only: :create, store: Broker.rate_limit_store,
               with: RATE_LIMITED

    def create
      payload = LoopbackCode.take(params[:code])
      raise Refusal.new(:invalid_code, 'The sign-in code is unknown, used or expired') if !payload

      attempt = SignInAttempt.find(payload.attempt_id)
      if !LoopbackCode.verifier_matches?(params[:code_verifier], payload.code_challenge)
        attempt&.fail!(:expired)
        raise Refusal.new(:invalid_code, 'The PKCE verifier does not match')
      end

      device = register!(payload)
      attempt&.redeem!
      render json: { device_id: device.id, login: payload.login,
                     email: device.user.email_address }, status: :created
    end

    def complete
      attempt = SignInAttempt.find(params[:id])
      if attempt.nil? || attempt.user_id != current_device.user_id
        raise Refusal.new(:not_found, 'Unknown sign-in attempt')
      end

      attempt.complete!
      render json: { state: attempt.state }
    end

    private

      def register!(payload)
        user = User.find(payload.user_id)
        name = params[:name].to_s.strip.first(100).presence || payload.device_name.presence
        device = user.devices.create!(name: name || 'Mac', public_jwk: proof.jwk,
                                      jwk_thumbprint: proof.thumbprint, last_used_at: Time.current,
                                      client: Device.client_for(request.user_agent))
        BrokerEvent.record!('device.registered', user_id: user.id, device_id: device.id,
                                                 client: device.client)
        device
      rescue ActiveRecord::RecordNotUnique
        raise Refusal.new(:invalid_request, 'This key is already registered')
      end
  end
end
