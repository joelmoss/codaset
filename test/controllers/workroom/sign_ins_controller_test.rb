# frozen_string_literal: true

require 'test_helper'

module Workroom
  class SignInsControllerTest < ActionDispatch::IntegrationTest
    include ActiveJob::TestHelper

    CHALLENGE = ('a' * 43).freeze

    def start(flow: 'mac', port: 53_682, code_challenge: CHALLENGE)
      # `port:` would be taken as the URL's port by the route helper, so the query is built here.
      get "#{workroom_sign_in_path}?#{{ flow:, port:, code_challenge:,
                                        device_name: 'Studio' }.to_query}"
      Rack::Utils.parse_query(URI(response.location).query)['state']
    end

    def stub_github_user(id: 555, login: 'octo', email: 'new@codaset.test', verified: true)
      stub_request(:post, 'https://github.com/login/oauth/access_token').to_return(
        headers: json_headers,
        body: { access_token: 'gho_x', expires_in: 28_800, refresh_token: 'ghr_x',
                refresh_token_expires_in: 15_897_600 }.to_json
      )
      stub_request(:get, "#{GITHUB_API}/user")
        .to_return(headers: json_headers, body: { id:, login: }.to_json)
      stub_request(:get, "#{GITHUB_API}/user/emails").to_return(
        headers: json_headers, body: [{ email:, primary: true, verified: }].to_json
      )
    end

    test 'start redirects to GitHub with a state and remembers the Mac details' do
      state = start

      assert_match %r{\Ahttps://github.com/login/oauth/authorize}, response.location
      assert_predicate state, :present?
    end

    test 'missing broker secrets send the browser to the unavailable page' do
      original = Broker.method(:missing_secrets)
      Broker.define_singleton_method(:missing_secrets) { ['github_app.client_id'] }
      begin
        get workroom_sign_in_path
      ensure
        Broker.define_singleton_method(:missing_secrets, original)
      end

      assert_redirected_to workroom_sign_in_result_path
      follow_redirect!

      assert_response :service_unavailable
      assert_select 'h1', 'Sign-in is unavailable right now'
    end

    test 'too many starts send the browser to the rate-limited page' do
      10.times { start }
      get workroom_sign_in_path

      assert_redirected_to workroom_sign_in_result_path
      follow_redirect!

      assert_response :too_many_requests
      assert_select 'h1', 'Too many attempts'
    end

    test 'the result page keeps the outcome out of its URL, and is the sign-in entry once read' do
      get workroom_account_link_path

      assert_equal workroom_sign_in_result_url, response.location
      follow_redirect!

      assert_select 'h1', 'This sign-in link has expired'
      get workroom_sign_in_result_path

      assert_select 'h1', 'Sign in to manage Workroom access'
    end

    test 'the result page includes its sideloaded assets' do
      get workroom_sign_in_result_path

      assert_not_includes response.body, '<!-- [PROSCENIUM_STYLESHEETS] -->'
      assert_select 'link[rel=stylesheet][href*="layouts/sessions"]'
    end

    test 'refuses a Mac start without a valid port or challenge' do
      get "#{workroom_sign_in_path}?#{{ flow: 'mac', port: 80,
                                        code_challenge: CHALLENGE }.to_query}"

      assert_response :bad_request
      assert_select 'h1', 'This sign-in link has expired'
    end

    test 'a new GitHub account creates a Codaset user and sends the browser to the loopback' do
      state = start
      stub_github_user

      assert_difference -> { User.count } do
        get workroom_sign_in_callback_path(code: 'abc', state:)
      end

      assert_match %r{\Ahttp://127.0.0.1:53682/callback\?attempt=.+&code=.+\z}, response.location
      user = User.find_by(email_address: 'new@codaset.test')

      assert_equal 'octo', user.github_identity.login
      assert_equal 'gho_x', user.github_identity.access_token
      assert_not_includes response.location, 'new@codaset.test'
      assert_not_includes response.location, 'octo'
    end

    test 'signing in again with the same GitHub account reaches the same user' do
      stub_github_user
      get workroom_sign_in_callback_path(code: 'abc', state: start)
      first = Broker::SignInAttempt.find(Rack::Utils.parse_query(URI(response.location).query)['attempt'])

      assert_no_difference ['User.count', 'GithubIdentity.count'] do
        get workroom_sign_in_callback_path(code: 'abc', state: start)
      end
      second = Broker::SignInAttempt.find(Rack::Utils.parse_query(URI(response.location).query)['attempt'])

      assert_not_equal first.id, second.id
      assert_equal first.user_id, second.user_id
      assert_equal User.find_by!(email_address: 'new@codaset.test').id, second.user_id
    end

    test 'a state mismatch is an expired link' do
      start
      get workroom_sign_in_callback_path(code: 'abc', state: 'forged')

      assert_select 'h1', 'This sign-in link has expired'
      assert_select 'p', 'Start again from Workroom on your Mac.'
    end

    test 'cancelling on GitHub says so' do
      state = start
      get workroom_sign_in_callback_path(error: 'access_denied', state:)

      assert_select 'h1', 'Sign-in cancelled'
    end

    test 'GitHub down says so' do
      state = start
      stub_request(:post, 'https://github.com/login/oauth/access_token').to_return(status: 503)

      get workroom_sign_in_callback_path(code: 'abc', state:)

      assert_select 'h1', "GitHub isn't responding"
    end

    test 'an unverified email cannot sign in' do
      state = start
      stub_github_user(verified: false)

      get workroom_sign_in_callback_path(code: 'abc', state:)

      assert_select 'h1', 'Your GitHub account has no verified email'
    end

    test 'an existing unlinked account goes to the email-code step' do
      state = start(flow: 'web')
      stub_github_user(email: users(:one).email_address)

      assert_emails 1 do
        perform_enqueued_jobs { get workroom_sign_in_callback_path(code: 'abc', state:) }
      end
      assert_redirected_to workroom_account_link_path
      assert_nil users(:one).reload.github_identity
    end

    # Each code allows five guesses, so codes per address are capped as the email sign-in caps them.
    test 'a fourth account-link code for one address within 15 minutes is refused' do
      stub_github_user(email: users(:one).email_address)
      3.times do
        get workroom_sign_in_callback_path(code: 'abc', state: start(flow: 'web'))

        assert_redirected_to workroom_account_link_path
      end

      assert_no_emails do
        perform_enqueued_jobs do
          get workroom_sign_in_callback_path(code: 'abc', state: start(flow: 'web'))
        end
      end
      assert_response :too_many_requests
      assert_select 'h1', 'Too many attempts'
    end

    test 'an account linked to another GitHub user is refused without naming it' do
      broker_identity(users(:one), github_user_id: 1, login: 'someone-else')
      state = start(flow: 'web')
      stub_github_user(id: 2, email: users(:one).email_address)

      get workroom_sign_in_callback_path(code: 'abc', state:)

      assert_select 'h1', 'This Codaset account is linked to a different GitHub account'
      assert_not_includes response.body, 'someone-else'
    end

    test 'web sign-in starts a session and returns to the requested page' do
      get workroom_account_path(repository: 'acme/api')
      state = start(flow: 'web')
      stub_github_user

      get workroom_sign_in_callback_path(code: 'abc', state:)

      assert_redirected_to workroom_account_url(repository: 'acme/api')
    end

    test 'a Solid Cache failure fails sign-in closed' do
      state = start
      stub_github_user
      original = Broker::SignInAttempt.method(:create!)
      Broker::SignInAttempt.define_singleton_method(:create!) { |**| raise IOError, 'cache down' }
      begin
        get workroom_sign_in_callback_path(code: 'abc', state:)
      ensure
        Broker::SignInAttempt.define_singleton_method(:create!, original)
      end

      assert_response :service_unavailable
      assert_select 'h1', 'Sign-in is unavailable right now'
    end

    # -- The result page (eng R35, R37) --------------------------------------------------------

    def attempt_for_this_browser(state: 'pending')
      state_param = start
      stub_github_user
      get workroom_sign_in_callback_path(code: 'abc', state: state_param)
      attempt = Broker::SignInAttempt.find(Rack::Utils.parse_query(URI(response.location).query)['attempt'])
      attempt.redeem! if %w[redeemed completed].include?(state)
      attempt.complete! if state == 'completed'
      attempt
    end

    test 'completed shows who is signed in' do
      attempt = attempt_for_this_browser(state: 'completed')
      get workroom_sign_in_outcome_path(attempt.id)

      assert_select 'h1', 'Workroom is signed in'
      assert_includes response.body, '@octo'
    end

    test 'redeemed but not completed refreshes, then says it did not finish' do
      attempt = attempt_for_this_browser(state: 'redeemed')
      get workroom_sign_in_outcome_path(attempt.id)

      assert_select 'h1', 'Finishing sign-in…'
      assert_match(/\A2;url=.*n=1\z/, response.headers['Refresh'])

      get workroom_sign_in_outcome_path(attempt.id, n: 5)

      assert_select 'h1', "Workroom didn't finish signing in"
    end

    test 'another browser sees the expired page' do
      attempt = attempt_for_this_browser(state: 'completed')
      cookies.delete('workroom_browser')
      get workroom_sign_in_outcome_path(attempt.id)

      assert_select 'h1', 'This sign-in link has expired'
    end

    test 'two sign-ins in one browser each end on their own outcome' do
      first = attempt_for_this_browser(state: 'completed')
      second = attempt_for_this_browser

      get workroom_sign_in_outcome_path(first.id)

      assert_select 'h1', 'Workroom is signed in'

      get workroom_sign_in_outcome_path(second.id, n: 5)

      assert_select 'h1', 'This sign-in link has expired'
    end
  end
end
