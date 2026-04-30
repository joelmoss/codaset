# frozen_string_literal: true

class OneTimePasscodesMailer < ApplicationMailer
  def sign_in(one_time_passcode, encrypted_code = nil)
    encrypted_code ||= OneTimePasscode.encrypt_code(one_time_passcode.code)

    @code = OneTimePasscode.decrypt_code(encrypted_code)
    @magic_url = magic_session_url(token: one_time_passcode.generate_token_for(:magic_link))
    @expires_in_minutes = OneTimePasscode::EXPIRES_IN.in_minutes.to_i
    @email_address = one_time_passcode.email_address

    mail to: @email_address
  end
end
