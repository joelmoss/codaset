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

    def private_access = Rails.application.config.x.access.policy

    def authenticated?
      resume_session
    end

    def require_authentication
      resume_session || request_authentication
    end

    def resume_session
      Current.session ||= Session.resume(cookies.signed[:session_id])
    end

    def request_authentication
      return head :not_found if private_access

      session[:return_to_after_authenticating] = request.url
      redirect_to new_session_path
    end

    def redirect_if_authenticated
      if private_access
        return head :not_found if !private_access.enabled?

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
