# frozen_string_literal: true

require 'test_helper'

class OneTimePasscodesMailerTest < ActionMailer::TestCase
  test 'sign_in includes plaintext code and magic link in html and text bodies' do
    otp = create_otp(email_address: 'person@example.com')
    encrypted_code = OneTimePasscode.encrypt_code('123456')
    mail = OneTimePasscodesMailer.sign_in(otp, encrypted_code)

    assert_equal ['person@example.com'], mail.to
    assert_equal ['no-reply@codaset.dev'], mail.from
    assert_equal 'Your sign-in code', mail.subject
    assert_includes mail.html_part.body.to_s, '123456'
    assert_includes mail.html_part.body.to_s, '/session/verify/'
    assert_includes mail.text_part.body.to_s, '123456'
    assert_includes mail.text_part.body.to_s, '/session/verify/'
  end

  private

    def create_otp(email_address:, code: '123456')
      OneTimePasscode.create!(
        email_address: email_address,
        code_digest: BCrypt::Password.create(code),
        expires_at: 15.minutes.from_now
      )
    end
end
