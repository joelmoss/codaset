# frozen_string_literal: true

module ControllerConcerns
  # What happens once a GitHub sign-in (and any account link) has succeeded, shared by the
  # callback and the account-link step, and how every outcome page is rendered.
  #
  # Mac flow: create the server-side sign-in attempt (bound to this browser's nonce cookie), issue
  # a 60-second loopback code, and send the browser to the Mac's 127.0.0.1 listener. Web flow:
  # start a Codaset session and return to the page that asked for sign-in.
  module WorkroomSignIn
    extend ActiveSupport::Concern

    BROWSER_COOKIE = :workroom_browser
    PORTS = (1024..65_535)

    private

      def complete_sign_in(user, login, pending)
        pending = pending.to_h.stringify_keys
        return complete_web_sign_in(user) if pending['flow'] != 'mac'

        code, attempt = issue_loopback(user, login, pending)
        # The attempt and code live in Broker.cache; if it cannot store them, fail closed (Q10).
        if !code
          return render_outcome(:service_unavailable, flow: 'mac',
                                                      status: :service_unavailable)
        end

        redirect_to "http://127.0.0.1:#{pending['port'].to_i}/callback?" \
                    "#{{ code:, attempt: attempt.id }.to_query}", allow_other_host: true
      end

      def issue_loopback(user, login, pending)
        attempt = Broker::SignInAttempt.create!(user:, login:, nonce: browser_nonce)
        code = Broker::LoopbackCode.issue!(
          user_id: user.id, login:, code_challenge: pending['code_challenge'],
          attempt_id: attempt.id, device_name: pending['device_name']
        )
        [code, attempt]
      rescue StandardError => e
        Rails.logger.error("[broker] sign-in attempt could not be stored: #{e.class}")
        nil
      end

      def complete_web_sign_in(user)
        start_new_session_for(user)
        redirect_to session.delete(:return_to_after_authenticating) || workroom_account_url
      end

      def browser_nonce
        cookies.signed[BROWSER_COOKIE].presence || SecureRandom.urlsafe_base64(24).tap do |nonce|
          cookies.signed.permanent[BROWSER_COOKIE] =
            { value: nonce, httponly: true, same_site: :lax }
        end
      end

      def render_outcome(outcome, flow: 'web', status: :ok, attempt: nil)
        render Views::Workroom::Outcome.new(outcome:, flow:, attempt:), status:
      end

      # An outcome decided in a before_action redirects to the result page instead of rendering:
      # Proscenium swaps its asset placeholders in an after_action, which Rails skips once a
      # before_action renders, so the page would arrive without its CSS or JS. The outcome rides in
      # the flash, so no cause travels in a URL (eng R35).
      def redirect_to_outcome(outcome, flow: 'web', status: :ok)
        flash[:workroom_outcome] = { 'outcome' => outcome.to_s, 'flow' => flow,
                                     'status' => Rack::Utils.status_code(status) }
        redirect_to workroom_sign_in_result_path, status: :see_other
      end

      def require_broker_secrets
        return if Broker.missing_secrets.empty?

        Rails.logger.error("[broker] missing secrets: #{Broker.missing_secrets.join(', ')}")
        redirect_to_outcome(:service_unavailable, status: :service_unavailable)
      end
  end
end
