# frozen_string_literal: true

module Broker
  # The Workroom broker's machine endpoints, called by the Mac and by remote workrooms' agents.
  #
  # ActionController::API: no cookies, no CSRF, no session. Every request is authenticated only by
  # its proof (`Broker::Proof`), bound to the method and URL, and checked against the key it was
  # signed with. Responses are JSON; refusals are `{ error: code, message: }` with a typed code the
  # clients switch on (workroom#251).
  #
  # Before anything else each request checks the broker's secrets (503 naming what is missing),
  # and re-queues revocations whose job was lost (`IssuedToken.sweep!`, eng R30).
  class BaseController < ActionController::API
    RATE_LIMITED = -> { raise Refusal, :rate_limited }

    before_action :require_secrets
    before_action :sweep_revocations
    before_action :proof
    after_action :log_request

    rescue_from Refusal do |refusal|
      @outcome = refusal.code
      render json: refusal.to_h, status: refusal.status
    end
    rescue_from Proof::Invalid do |error|
      @outcome = :invalid_proof
      render json: { error: :invalid_proof, message: error.message }, status: :unauthorized
    end
    # After Invalid: rescue_from tries the last declaration first, and Stale is an Invalid.
    rescue_from Proof::Stale do |error|
      @outcome = :stale_proof
      response.headers['Date'] = Time.current.httpdate
      render json: { error: :stale_proof, message: error.message }, status: :unauthorized
    end
    rescue_from Proof::StoreUnavailable do
      @outcome = :replay_store_unavailable
      render json: { error: :replay_store_unavailable }, status: :service_unavailable
    end

    private

      def require_secrets
        missing = Broker.missing_secrets
        return if missing.empty?

        Rails.logger.error("[broker] missing secrets: #{missing.join(', ')}")
        @outcome = :broker_unavailable
        render json: { error: :broker_unavailable, missing: }, status: :service_unavailable
      end

      def sweep_revocations
        IssuedToken.sweep!
      rescue StandardError => e
        Rails.logger.warn("[broker] revocation sweep failed: #{e.class}")
      end

      # Verifies the request's proof: bound to the routed method and the request's URL without its
      # query string. Production pins the origin (`config.x.broker_origin`) rather than trusting
      # the Host and X-Forwarded-* headers, so a proof signed for another host never verifies here.
      def proof
        origin = Rails.configuration.x.broker_origin.presence || request.base_url
        @proof ||= Proof.verify!(request.headers['DPoP'], method: request.request_method,
                                                          url: origin + request.path)
      end

      def current_device
        @current_device ||= Device.active.find_by(jwk_thumbprint: proof.thumbprint).tap do |device|
          raise Refusal, :unknown_key if device.nil?

          # The client changes when the Mac's app updates; a request without one keeps the last.
          client = Device.client_for(request.user_agent) || device.client
          if stale_last_used?(device) || device.client != client
            device.update!(last_used_at: Time.current, client:)
          end
        end
      end

      def current_grant
        @current_grant ||= WorkroomGrant.find_by(agent_jwk_thumbprint: proof.thumbprint) ||
                           raise(Refusal, :unknown_key)
      end

      def stale_last_used?(device) = device.last_used_at.nil? || device.last_used_at < 5.minutes.ago

      # One structured line per request (CEO O1).
      def log_request
        Rails.logger.info(
          "[broker] #{controller_name}##{action_name} status=#{response.status} " \
          "outcome=#{@outcome || :ok} device=#{@current_device&.id} grant=#{@current_grant&.id} " \
          "client=#{Device.client_for(request.user_agent).inspect} request_id=#{request.request_id}"
        )
      end
  end
end
