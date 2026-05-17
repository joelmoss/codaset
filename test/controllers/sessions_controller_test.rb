# frozen_string_literal: true

require 'test_helper'

class SessionsControllerTest < ActionDispatch::IntegrationTest
  fixture 'default'

  setup do
    @user = fixture.user_one
    ActionMailer::Base.deliveries.clear
    OneTimePasscodesController::RATE_LIMIT_STORE.clear
  end

  test 'new' do
    get new_session_path
    assert_response :success
  end

  test 'new redirects authenticated users to root' do
    sign_in_as(@user)

    get new_session_path

    assert_redirected_to root_path
  end

  test 'verify redirects to sign in when no code is pending' do
    get verify_session_path

    assert_redirected_to new_session_path
  end

  test 'verify redirects authenticated users to root' do
    sign_in_as(@user)

    get verify_session_path

    assert_redirected_to root_path
  end

  test 'create redirects authenticated users to root without consuming a code' do
    request_code(@user.email_address)
    sign_in_as(@user)

    post session_path, params: { code: delivered_code }

    assert_redirected_to root_path
    assert_not_predicate OneTimePasscode.last, :used?
  end

  test 'create with valid code starts a session and consumes sibling codes' do
    request_code(@user.email_address)
    sibling = create_otp(email_address: @user.email_address)

    post session_path, params: { code: delivered_code }

    assert_redirected_to root_path
    assert cookies[:session_id]
    assert_predicate OneTimePasscode.last, :used?
    assert_not OneTimePasscode.exists?(sibling.id)
  end

  test 'create with invalid code increments attempts and shows generic error' do
    otp = request_code(@user.email_address)

    post session_path, params: { code: different_code(delivered_code) }

    assert_redirected_to verify_session_path
    assert_nil cookies[:session_id]
    assert_equal 1, otp.reload.attempts
  end

  test 'magic link starts a session' do
    otp = create_otp(email_address: @user.email_address)

    get magic_session_path(token: otp.generate_token_for(:magic_link))

    assert_redirected_to root_path
    assert cookies[:session_id]
    assert_predicate otp.reload, :used?
  end

  test 'reused magic link returns generic error' do
    otp = create_otp(email_address: @user.email_address)
    token = otp.generate_token_for(:magic_link)

    get magic_session_path(token: token)
    sign_out
    get magic_session_path(token: token)

    assert_redirected_to verify_session_path
  end

  test 'tampered magic link returns generic error' do
    get magic_session_path(token: 'invalid-token')

    assert_redirected_to verify_session_path
    assert_nil cookies[:session_id]
  end

  test 'expired code returns generic error' do
    request_code(@user.email_address)

    travel 16.minutes do
      post session_path, params: { code: delivered_code }
    end

    assert_redirected_to verify_session_path
    assert_nil cookies[:session_id]
  end

  test 'locked code returns generic error without incrementing attempts again' do
    otp = request_code(@user.email_address)
    bad_code = different_code(delivered_code)

    5.times do |index|
      post session_path,
           params: { code: bad_code },
           headers: { 'REMOTE_ADDR' => "198.51.100.#{index}" }
    end

    assert_equal 5, otp.reload.attempts

    post session_path, params: { code: bad_code }, headers: { 'REMOTE_ADDR' => '198.51.100.99' }

    assert_redirected_to verify_session_path
    assert_equal 5, otp.reload.attempts
  end

  test 'first-time email creates user on successful verify' do
    request_code(' New.Person@example.com ')

    assert_difference -> { User.count }, 1 do
      post session_path, params: { code: delivered_code }
    end

    assert_equal 'new.person@example.com', User.order(:created_at).last.email_address
  end

  test 'destroy' do
    sign_in_as(@user)

    delete session_path

    assert_redirected_to new_session_path
    assert_empty cookies[:session_id]
  end

  private

    def request_code(email_address)
      perform_enqueued_jobs do
        post one_time_passcodes_path, params: { email_address: email_address }
      end

      OneTimePasscode.order(:created_at).last
    end

    def delivered_code
      ActionMailer::Base.deliveries.last.text_part.body.to_s[/\b\d{6}\b/]
    end

    def different_code(code)
      code == '000000' ? '000001' : '000000'
    end

    def create_otp(email_address:, code: '123456', **attributes)
      OneTimePasscode.create!(
        {
          email_address: email_address,
          code_digest: BCrypt::Password.create(code),
          expires_at: 15.minutes.from_now
        }.merge(attributes)
      )
    end
end
