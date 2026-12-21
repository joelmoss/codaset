# frozen_string_literal: true

module ControllerConcerns::Authentication
  extend ActiveSupport::Concern

  included do
    before_action :require_authentication
    helper_method :authenticated?
  end

  class_methods do
    def allow_unauthenticated_access(**)
      skip_before_action(:require_authentication, **)
    end
  end

  private

    def authenticated?
      resume_session
    end

    def require_authentication
      resume_session || request_authentication
    end

    def resume_session
      Current.session ||= Session.resume(cookies.signed[:session_id])
    end

    # Let Rails serve the same public 404 as an unknown URL, without rendering the app layout.
    def hide_private_page
      if request.get? && request.format.html? && params[:sync_fragment].blank?
        raise ActionController::RoutingError, 'Not Found'
      end

      head :not_found
    end

    def request_authentication
      return hide_private_page if PrivateAccess.current

      session[:return_to_after_authenticating] = request.url
      redirect_to new_session_path
    end

    def prepare_sign_in
      if (policy = PrivateAccess.current)
        return hide_private_page if !policy.enabled?

        response.set_header('X-Robots-Tag', 'noindex')
      end
      redirect_to root_path if authenticated?
    end

    def after_authentication_url
      session.delete(:return_to_after_authenticating) || root_url
    end

    def start_new_session_for(user)
      user.sessions.create!(user_agent: request.user_agent,
                            ip_address: request.remote_ip).tap do |session|
        Current.session = session
        cookies.signed.permanent[:session_id] =
          { value: session.id, httponly: true, same_site: :lax }
      end
    end

    def terminate_session
      Current.session.destroy
      cookies.delete(:session_id)
    end
end
