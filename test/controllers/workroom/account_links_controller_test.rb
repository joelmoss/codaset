# frozen_string_literal: true

require 'test_helper'

module Workroom
  class AccountLinksControllerTest < ActionDispatch::IntegrationTest
    include ActiveJob::TestHelper

    setup do
      @user = users(:one)
      get workroom_sign_in_path(flow: 'web')
      state = Rack::Utils.parse_query(URI(response.location).query)['state']
      stub_request(:post, 'https://github.com/login/oauth/access_token').to_return(
        headers: json_headers, body: { access_token: 'gho_x', expires_in: 28_800,
                                       refresh_token: 'ghr_x' }.to_json
      )
      stub_request(:get, "#{GITHUB_API}/user")
        .to_return(headers: json_headers, body: { id: 777, login: 'octo' }.to_json)
      stub_request(:get, "#{GITHUB_API}/user/emails").to_return(
        headers: json_headers,
        body: [{ email: @user.email_address, primary: true, verified: true }].to_json
      )
      perform_enqueued_jobs { get workroom_sign_in_callback_path(code: 'abc', state:) }
      @code = ActionMailer::Base.deliveries.last.text_part.body.to_s[/\b\d{6}\b/]
    end

    test 'the page says what is being linked, with a labelled field' do
      get workroom_account_link_path

      assert_select 'h1', 'Link GitHub to your Codaset account'
      assert_select 'label[for=code]', 'Email code'
      assert_select 'a', 'Use a different GitHub account'
    end

    test 'the right code links the accounts and signs in' do
      post workroom_account_link_path, params: { code: @code }

      assert_redirected_to workroom_account_url
      assert_equal 777, @user.reload.github_identity.github_user_id
    end

    test 'a wrong code says so and links nothing' do
      post workroom_account_link_path, params: { code: @code == '000000' ? '111111' : '000000' }
      follow_redirect!

      assert_select 'small#code-error', "That code doesn't match the latest email."
      assert_nil @user.reload.github_identity
    end

    test 'five wrong codes end the attempt' do
      wrong = @code == '000000' ? '111111' : '000000'
      5.times { post workroom_account_link_path, params: { code: wrong } }

      assert_select 'h1', 'Too many attempts'
      get workroom_account_link_path

      assert_redirected_to workroom_sign_in_result_path
      follow_redirect!

      assert_select 'h1', 'This sign-in link has expired'
    end

    test 'resend sends a new code' do
      assert_emails 1 do
        perform_enqueued_jobs { post workroom_account_link_resend_path }
      end
      follow_redirect!

      assert_select 'p[role=status]', 'New code sent.'
    end
  end
end
