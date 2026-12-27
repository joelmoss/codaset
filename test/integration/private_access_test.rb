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

  test 'the CLI installer redirects to the latest release with private access disabled' do
    configure(enabled: '0')
    get '/cli/install.sh'
    assert_response :found
    assert_redirected_to 'https://github.com/joelmoss/codaset/releases/latest/download/install.sh'
  end

  test 'without a private access policy the landing page is public but cards require sign-in' do
    @access.policy = nil

    get root_path
    assert_response :success
    assert_landing_page

    get root_path(sync_fragment: 1)
    assert_response :unauthorized

    get cards_path
    assert_redirected_to new_session_path
  end

  test 'the public root hides sign-in and the same URL opens the dashboard for the operator' do
    get root_path
    assert_response :success
    assert_landing_page
    assert_select 'a[href*="/session"]', count: 0

    get cards_path
    assert_response :not_found

    get new_session_path
    assert_response :success
    assert_includes response.headers['X-Robots-Tag'], 'noindex'

    sign_in_as(users(:one))
    get root_path
    assert_select 'nav[data-card-views] a', text: /Assigned to me/
  end

  test 'a retired session sees the public 404 page on a private URL' do
    # Use the public error handler rather than the test environment's exception debugger.
    env = Rails.application.env_config
    key = 'action_dispatch.show_detailed_exceptions'
    previous = env[key]
    env[key] = false

    sign_in_as(users(:one))
    users(:one).sessions.destroy_all
    get cards_path
    assert_response :not_found
    assert_equal Rails.public_path.join('404.html').read, response.body

    configure(enabled: '0')
    get new_session_path
    assert_response :not_found
    assert_equal Rails.public_path.join('404.html').read, response.body
  ensure
    env[key] = previous
  end

  test 'an old Overview link reveals nothing to a signed-out visitor' do
    get overview_organisation_project_path(SecureRandom.uuid, SecureRandom.uuid)
    assert_response :not_found
  end

  test 'signed-out fragment and JSON requests do not receive an HTML error page' do
    get cards_path(sync_fragment: 1)
    assert_response :not_found
    assert_empty response.body

    get cards_path, as: :json
    assert_response :not_found
    assert_empty response.body
  end

  test 'an expired dashboard fragment asks the sync client to sign out' do
    sign_in_as(users(:one))
    get root_path(sync_fragment: 1)
    assert_select 'sync-stream'
    users(:one).sessions.destroy_all
    get root_path(sync_fragment: 1)
    assert_response :unauthorized
    get root_path
    assert_landing_page
  end

  test 'missing or disabled access and empty allowlists fail closed even with a session' do
    sign_in_as(users(:one))
    [{ enabled: nil }, { enabled: '0' }, { emails: nil }, { emails: ' , ' }].each do |settings|
      configure(**settings)
      get root_path
      assert_landing_page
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

  test 'removal retires every session even if the address returns before the next request' do
    user = users(:one)
    other = open_session
    other.sign_in_as(user)
    sign_in_as(user)
    get cards_path
    assert_response :success

    configure(emails: 'other@example.test')
    Rack::Builder.parse_file(Rails.root.join('config.ru').to_s)
    configure
    Rack::Builder.parse_file(Rails.root.join('config.ru').to_s)

    get cards_path
    assert_response :not_found
    other.get cards_path
    other.assert_response :not_found

    code, = request_credentials(@email)
    post session_path, params: { code: }
    assert_redirected_to root_path
    get cards_path
    assert_response :success
    assert_equal user.id, User.find_by!(email_address: @email).id
  end

  test 'sign-out deletes the session even when the disconnect cannot be published' do
    sign_in_as(users(:one))
    assert_error_reported(RedisClient::CannotConnectError) do
      without_cable { delete session_path }
    end
    assert_redirected_to new_session_path
    assert_empty Session.where(user: users(:one))
    get cards_path
    assert_response :not_found
  end

  test 'boot commits every revocation and reports disconnects it cannot publish' do
    other = open_session
    other.sign_in_as(users(:two))
    sign_in_as(users(:one))
    configure(emails: 'other@example.test')
    reports = capture_error_reports(RedisClient::CannotConnectError) do
      without_cable { Rack::Builder.parse_file(Rails.root.join('config.ru').to_s) }
    end
    assert_equal 2, reports.size
    assert_empty Session.where(user: [users(:one), users(:two)])

    sign_in_as(users(:one))
    configure(enabled: '0')
    assert_error_reported(RedisClient::CannotConnectError) do
      without_cable { PrivateAccess.current.apply! }
    end
    assert Session.exists?(user: users(:one))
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

  test 'attribution addresses cannot receive credentials even if listed by mistake' do
    placeholders = %w[octo+bot@github.invalid former+u2@shortcut.invalid]
    configure(emails: [@email, *placeholders].join(','))
    assert_no_difference 'OneTimePasscode.count' do
      assert_no_enqueued_emails do
        placeholders.each do |email|
          post one_time_passcodes_path, params: { email_address: email }
          verification_screen(email)
        end
      end
    end
  end

  test 're-adding a pending address cannot revive its code or magic link' do
    email = 'pending@example.test'
    configure(emails: email)
    code, link = request_credentials(email)
    configure(emails: '')
    PrivateAccess.current.apply!
    configure(emails: email)
    PrivateAccess.current.apply!

    assert_no_difference ['User.count', 'Session.count'] do
      post session_path, params: { code: }
      assert_redirected_to verify_session_path
      get link
      assert_redirected_to verify_session_path
    end
  end

  test 'the emailed code and magic link each open a persistent dashboard session' do
    code, = request_credentials(@email)
    post session_path, params: { code: }
    assert_redirected_to root_path
    follow_redirect!
    assert_select 'nav[data-card-views] a', text: /Assigned to me/
    delete session_path

    _, link = request_credentials(@email)
    get link
    assert_includes request.filtered_path, 'token=[FILTERED]'
    assert_redirected_to root_path
    follow_redirect!
    assert_select 'nav[data-card-views] a', text: /Assigned to me/
  end

  private

    def assert_landing_page
      assert_select 'h1', 'Codaset'
      assert_select 'meta[name="viewport"][content*="width=device-width"]'
      assert_select 'link[rel="stylesheet"][href*="landing_page"]'
      assert_select 'sync-stream', count: 0
    end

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

    # Every publish fails as it does with Redis down. Hand-rolled: minitest 6 has no `stub`.
    def without_cable
      server = ActionCable.server
      server.define_singleton_method(:broadcast) do |*|
        raise RedisClient::CannotConnectError, 'Connection refused'
      end
      yield
    ensure
      server.singleton_class.remove_method(:broadcast)
    end

    def configure(enabled: '1', emails: @email)
      @access.policy = PrivateAccess.new('PRIVATE_ACCESS' => enabled,
                                         'PRIVATE_ACCESS_EMAILS' => emails)
    end
end
