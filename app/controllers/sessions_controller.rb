# frozen_string_literal: true

class SessionsController < ApplicationController
  class InvalidAuthentication < StandardError; end

  allow_unauthenticated_access only: %i[new verify create]
  before_action :prepare_sign_in, only: %i[new verify create]
  rate_limit to: 5, within: 3.minutes, only: :create, with: lambda {
    redirect_to verify_session_path, alert: invalid_code_message
  }

  def new; end

  def verify
    redirect_to new_session_path if session[:pending_otp_id].blank?
  end

  def create
    otp = one_time_passcode
    authenticated = false

    otp.with_lock do # rubocop:disable Codaset/LockOutsideLockOrder -- a passcode row, no card; nothing else locks one
      raise InvalidAuthentication if !otp.verifiable?
      raise InvalidAuthentication if !PrivateAccess.allows?(otp.email_address)

      if valid_credential?(otp)
        user = User.find_or_create_by!(email_address: otp.email_address)
        otp.consume!
        start_new_session_for(user)
        authenticated = true
      end
    end

    if authenticated
      clear_pending_otp
      redirect_to after_authentication_url
    else
      redirect_to verify_session_path, alert: invalid_code_message
    end
  rescue ActiveRecord::RecordNotFound, ActiveRecord::RecordInvalid,
         ActiveSupport::MessageVerifier::InvalidSignature, InvalidAuthentication
    redirect_to verify_session_path, alert: invalid_code_message
  end

  def destroy
    clear_pending_otp
    terminate_session
    redirect_to new_session_path, status: :see_other
  end

  private

    def clear_pending_otp
      session.delete(:pending_otp_id)
      session.delete(:pending_otp_email)
    end

    def one_time_passcode
      raise InvalidAuthentication if request.get? && params[:token].blank?

      if params[:token].present?
        OneTimePasscode.find_by_token_for!(:magic_link, params[:token])
      else
        OneTimePasscode.find(session[:pending_otp_id])
      end
    end

    def valid_credential?(otp)
      params[:token].present? || otp.verify(params[:code])
    end

    def invalid_code_message
      I18n.t('authentication.invalid_code')
    end
end
