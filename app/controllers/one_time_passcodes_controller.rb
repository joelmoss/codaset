# frozen_string_literal: true

class OneTimePasscodesController < ApplicationController
  RATE_LIMIT_STORE = ActiveSupport::Cache::MemoryStore.new
  CREATE_RATE_LIMIT_STORE = Rails.env.test? ? RATE_LIMIT_STORE : cache_store

  allow_unauthenticated_access only: :create
  before_action :redirect_if_authenticated, only: :create

  rate_limit(
    to: 5, within: 3.minutes, only: :create, name: 'ip', store: CREATE_RATE_LIMIT_STORE,
    with: lambda {
      redirect_to new_session_path, alert: I18n.t('authentication.try_again_later')
    }
  )
  rate_limit(
    to: 3, within: 15.minutes, only: :create, name: 'email',
    by: -> { normalized_email.presence || request.remote_ip }, store: CREATE_RATE_LIMIT_STORE,
    with: lambda {
      redirect_to new_session_path, alert: I18n.t('authentication.try_again_later')
    }
  )

  def create
    email = normalized_email
    if !private_access || private_access.allows?(email)
      otp = OneTimePasscode.generate_for(email_address: email, request:)
      encrypted_code = OneTimePasscode.encrypt_code(otp.code)
      OneTimePasscodesMailer.sign_in(otp, encrypted_code).deliver_later
      flash[:dev_otp_code] = otp.code if Rails.env.development?
    end

    # Keep the same session shape for both outcomes, replacing any earlier pending code.
    session[:pending_otp_id] = otp&.id || SecureRandom.uuid
    session[:pending_otp_email] = email.first(254)
    redirect_to verify_session_path, notice: I18n.t('authentication.code_sent')
  end

  private

    def normalized_email
      params[:email_address].to_s.strip.downcase
    end
end
