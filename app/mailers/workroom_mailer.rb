# frozen_string_literal: true

# Mail for the Workroom credential broker.
class WorkroomMailer < ApplicationMailer
  default from: 'Codaset <no-reply@codaset.dev>'

  # The account-link code (eng D8): the GitHub account's verified email already has a Codaset
  # account, so linking the two needs this code. Code only: there is no magic link, because the
  # link step is one browser's session. The code arrives encrypted: a queued mail cannot carry the
  # passcode record's in-memory code (only its digest is stored).
  def account_link_code(one_time_passcode, encrypted_code, login:)
    @code = OneTimePasscode.decrypt_code(encrypted_code)
    @login = login
    @expires_in_minutes = OneTimePasscode::EXPIRES_IN.in_minutes.to_i

    mail to: one_time_passcode.email_address,
         subject: "Link @#{login} to your Codaset account"
  end
end
