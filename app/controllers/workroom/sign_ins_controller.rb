# frozen_string_literal: true

module Workroom
  # Signing in to the Workroom broker with GitHub, from the Mac (loopback + PKCE, eng D6) or from
  # the web (for the Workroom access page), and the result page the Mac sends the browser to.
  class SignInsController < ApplicationController
    include ControllerConcerns::WorkroomSignIn

    CODE_CHALLENGE = /\A[A-Za-z0-9_-]{43,128}\z/
    PENDING = :workroom_sign_in
    REFRESHES = 5

    allow_unauthenticated_access
    before_action { @layout = Views::Layouts::Sessions }
    before_action :require_broker_secrets, only: %i[new callback]
    rate_limit to: 10, within: 1.minute, only: %i[new callback], store: Broker.rate_limit_store,
               with: -> { redirect_to_outcome(:rate_limited, status: :too_many_requests) }

    # The Mac's result page (eng R35, R37): says "signed in" only once the Mac has confirmed it
    # stored its key, and only to the browser that started the sign-in.
    def show
      attempt = Broker::SignInAttempt.find(params[:id])
      if !attempt&.for_browser?(cookies.signed[BROWSER_COOKIE])
        return render_outcome(:expired,
                              flow: 'mac')
      end

      case attempt.state
      when 'completed' then render_outcome(:signed_in, flow: 'mac', attempt:)
      when 'failed' then render_outcome(attempt.cause.to_sym, flow: 'mac')
      else still_finishing(attempt)
      end
    end

    # Where a before_action's outcome lands (see #redirect_to_outcome). With nothing in the flash —
    # a signed-out visitor sent here, or a refresh — it is the Workroom sign-in entry.
    def result
      shown = flash[:workroom_outcome] || { 'outcome' => 'signed_out' }
      render_outcome(shown['outcome'].to_sym, flow: shown.fetch('flow', 'web'),
                                              status: shown.fetch('status', 200))
    end

    # Starts a sign-in. The Mac passes flow=mac, the port its loopback listener is on, a PKCE
    # challenge and its name.
    def new
      pending = pending_sign_in
      return render_outcome(:expired, status: :bad_request) if pending.nil?

      session[PENDING] = pending
      redirect_to GithubApp.authorize_url(state: pending[:state],
                                          redirect_uri: workroom_sign_in_callback_url),
                  allow_other_host: true
    end

    # GitHub's redirect back, with a code or an error.
    def callback
      pending = session.delete(PENDING)&.stringify_keys
      flow = pending&.fetch('flow', 'web') || 'web'
      return render_outcome(:expired, flow:) if !valid_state?(pending)
      return render_outcome(:cancelled, flow:) if params[:error].present?
      return render_outcome(:expired, flow:) if params[:code].blank?

      result = Broker::GithubSignIn.start(code: params[:code],
                                          redirect_uri: workroom_sign_in_callback_url)
      case result.status
      when :signed_in then complete_sign_in(result.user, result.login, pending)
      when :link_required then begin_account_link(result, pending)
      else render_outcome(result.cause, flow:)
      end
    end

    private

      def pending_sign_in
        state = SecureRandom.urlsafe_base64(32)
        return { state:, flow: 'web' } if params[:flow] != 'mac'

        port = params[:port].to_s
        valid = port.match?(/\A\d+\z/) && PORTS.cover?(port.to_i) &&
                CODE_CHALLENGE.match?(params[:code_challenge].to_s)
        return if !valid

        { state:, flow: 'mac', port: port.to_i, code_challenge: params[:code_challenge],
          device_name: params[:device_name].to_s.strip.first(100) }
      end

      def valid_state?(pending)
        pending.present? && params[:state].present? &&
          ActiveSupport::SecurityUtils.secure_compare(pending['state'].to_s, params[:state].to_s)
      end

      # Refreshes every 2 s, five times; then a redeemed attempt did not finish and a pending one
      # never reached the Mac.
      def still_finishing(attempt)
        refreshes = params[:n].to_i
        if refreshes >= REFRESHES
          return render_outcome(attempt.redeemed? ? :not_finished : :expired, flow: 'mac')
        end

        # A Refresh header, not a meta tag: Phlex refuses to render http-equiv attributes.
        response.headers['Refresh'] =
          "2;url=#{workroom_sign_in_outcome_path(attempt.id, n: refreshes + 1)}"
        render_outcome(:finishing, flow: 'mac')
      end

      def begin_account_link(result, pending)
        if Broker.account_link_code_limited?(result.user.email_address)
          return render_outcome(:rate_limited, flow: pending['flow'], status: :too_many_requests)
        end

        otp = OneTimePasscode.generate_for(email_address: result.user.email_address, request:)
        WorkroomMailer.account_link_code(otp, OneTimePasscode.encrypt_code(otp.code),
                                         login: result.login).deliver_later
        link = Broker::PendingLink.create!(
          user_id: result.user.id, profile: result.profile, tokens: result.tokens,
          otp_id: otp.id, pending:
        )
        session[AccountLinksController::PENDING] = link.id
        redirect_to workroom_account_link_path
      rescue StandardError => e
        Rails.logger.error("[broker] account link could not start: #{e.class}")
        render_outcome(:service_unavailable, flow: pending['flow'], status: :service_unavailable)
      end
  end
end
