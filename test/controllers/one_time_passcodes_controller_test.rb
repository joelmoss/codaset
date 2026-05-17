# frozen_string_literal: true

require 'test_helper'

class OneTimePasscodesControllerTest < ActionDispatch::IntegrationTest
  fixture 'default'

  setup do
    @user = fixture.user_one
    ActionMailer::Base.deliveries.clear
    OneTimePasscodesController::RATE_LIMIT_STORE.clear
  end

  test 'create for new email defers user creation and redirects to verify' do
    assert_no_difference -> { User.count } do
      assert_difference -> { OneTimePasscode.count }, 1 do
        post one_time_passcodes_path, params: { email_address: ' New.Person@example.com ' }
      end
    end

    assert_redirected_to verify_session_path
    assert_enqueued_emails 1
    assert_equal 'new.person@example.com', OneTimePasscode.last.email_address
  end

  test 'create for existing email sends code without creating a user' do
    assert_no_difference -> { User.count } do
      post one_time_passcodes_path, params: { email_address: @user.email_address }
    end

    assert_redirected_to verify_session_path
    assert_enqueued_emails 1
  end

  test 'rate limit applies per IP' do
    5.times do
      post one_time_passcodes_path,
           params: { email_address: "#{SecureRandom.hex(4)}@example.com" },
           headers: { 'REMOTE_ADDR' => '203.0.113.10' }
    end

    assert_no_difference -> { OneTimePasscode.count } do
      post one_time_passcodes_path,
           params: { email_address: 'another@example.com' },
           headers: { 'REMOTE_ADDR' => '203.0.113.10' }
    end

    assert_redirected_to new_session_path
  end

  test 'create redirects authenticated users to root without sending a code' do
    sign_in_as(@user)

    assert_no_difference -> { OneTimePasscode.count } do
      post one_time_passcodes_path, params: { email_address: @user.email_address }
    end

    assert_redirected_to root_path
    assert_no_enqueued_emails
  end

  test 'rate limit applies per email across different IPs' do
    3.times do |index|
      post one_time_passcodes_path,
           params: { email_address: 'same@example.com' },
           headers: { 'REMOTE_ADDR' => "203.0.113.#{index}" }
    end

    assert_no_difference -> { OneTimePasscode.count } do
      post one_time_passcodes_path,
           params: { email_address: ' SAME@example.com ' },
           headers: { 'REMOTE_ADDR' => '203.0.113.99' }
    end

    assert_redirected_to new_session_path
  end
end
