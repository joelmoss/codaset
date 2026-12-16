# frozen_string_literal: true

require 'test_helper'

class PrivateAccessTest < ActionDispatch::IntegrationTest
  setup do
    @email = users(:one).email_address
    @access = Rails.application.config.x.access
    OneTimePasscodesController::RATE_LIMIT_STORE.clear
    configure
  end

  teardown { @access.policy = nil }

  test 'the public root hides sign-in and the same URL opens the dashboard for the operator' do
    get root_path
    assert_response :success
    assert_select 'h1', 'Codaset'
    assert_select 'a[href*="/session"]', count: 0

    get cards_path
    assert_response :not_found

    get new_session_path
    assert_response :success
    assert_includes response.headers['X-Robots-Tag'], 'noindex'

    sign_in_as(users(:one))
    get root_path
    assert_select 'a[role=tab]', text: /Assigned to me/
  end

  test 'missing or disabled access and empty allowlists fail closed even with a session' do
    sign_in_as(users(:one))
    [{ enabled: nil }, { enabled: '0' }, { emails: nil }, { emails: ' , ' }].each do |settings|
      configure(**settings)
      get root_path
      assert_select 'h1', 'Codaset'
      get new_session_path
      assert_response :not_found
      post one_time_passcodes_path, params: { email_address: @email }
      assert_response :not_found
      get cards_path
      assert_response :not_found
      get '/up'
      assert_response :success
      get '/sidekiq'
      assert_response :unauthorized
    end
  end

  test 'an existing session for another address cannot open the dashboard' do
    sign_in_as(users(:two))
    get root_path
    assert_select 'h1', 'Codaset'
    get cards_path
    assert_response :not_found
  end

  test 'both requests show the same verification screen but only approved addresses get mail' do
    configure(emails: "other@example.test, #{@email.upcase} ")
    assert_enqueued_emails 1 do
      post one_time_passcodes_path, params: { email_address: " #{@email.upcase} " }
    end
    approved = verification_screen(@email)

    denied = 'denied@example.test'
    assert_no_difference ['User.count', 'OneTimePasscode.count', 'Session.count'] do
      assert_no_enqueued_emails do
        post one_time_passcodes_path, params: { email_address: denied }
      end
      assert_equal approved, verification_screen(denied)
    end
  end

  test 'both emailed credentials are refused after removal before creating a user or session' do
    email = 'new@example.test'
    configure(emails: email)
    code, link = request_credentials(email)
    configure

    assert_no_difference ['User.count', 'Session.count'] do
      post session_path, params: { code: }
      assert_redirected_to verify_session_path
      get link
      assert_redirected_to verify_session_path
      assert_nil cookies[:session_id]
    end
  end

  test 'the emailed code and magic link each open a persistent dashboard session' do
    code, = request_credentials(@email)
    post session_path, params: { code: }
    assert_redirected_to root_path
    follow_redirect!
    assert_select 'a[role=tab]', text: /Assigned to me/
    delete session_path

    _, link = request_credentials(@email)
    get link
    assert_includes request.filtered_path, 'token=[FILTERED]'
    assert_redirected_to root_path
    follow_redirect!
    assert_select 'a[role=tab]', text: /Assigned to me/
  end

  private

    def request_credentials(email)
      perform_enqueued_jobs do
        post one_time_passcodes_path, params: { email_address: email }
      end
      mail = ActionMailer::Base.deliveries.last
      assert_equal [email], mail.to
      text = mail.text_part.decoded
      [text[/\b\d{6}\b/], URI.parse(text[%r{https?://\S+}]).request_uri]
    end

    def verification_screen(email)
      assert_redirected_to verify_session_path
      follow_redirect!
      assert_response :success
      assert_select 'strong', email
      assert_select 'p', text: /If this address has access/
      assert_select 'button', 'Resend code'
      assert_select 'input[name=email_address][value=?]', email
      assert_includes response.headers['X-Robots-Tag'], 'noindex'
      css_select('body').first.text.gsub(email, 'ADDRESS')
    end

    def configure(enabled: '1', emails: @email)
      @access.policy = PrivateAccess.new('PRIVATE_ACCESS' => enabled,
                                         'PRIVATE_ACCESS_EMAILS' => emails)
    end
end
