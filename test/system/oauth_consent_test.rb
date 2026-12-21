# frozen_string_literal: true

require 'application_system_test_case'

# The consent screen in a real browser, under private access as in dogfood: a signed-out visit
# signs in and comes back, the screen fits a phone, and allowing read access only returns to the
# client with a code. The local health endpoint stands in for a loopback callback.
class OauthConsentTest < ApplicationSystemTestCase
  setup do
    @user = User.create!(email_address: "consent-#{SecureRandom.hex(4)}@codaset.test")
    @access = Rails.application.config.x.access
    @access.policy = PrivateAccess.new('PRIVATE_ACCESS' => '1',
                                       'PRIVATE_ACCESS_EMAILS' => @user.email_address)
    @callback = "#{page.server.base_url}/up"
    @client = Doorkeeper::Application.create!(name: 'Claude', redirect_uri: @callback,
                                              scopes: 'read cards:write comments:write',
                                              confidential: false)
  end

  teardown do
    @access.policy = nil
    Doorkeeper::AccessToken.delete_all
    Doorkeeper::AccessGrant.delete_all
    Oauth::Grant.delete_all
    Doorkeeper::Application.delete_all
  end

  test 'signing in from the consent link, then allowing read access only' do
    page.driver.with_playwright_page { it.set_viewport_size(width: 390, height: 844) }
    visit authorize_url
    assert_current_path new_session_path

    sign_in(page, @user)

    assert_selector 'h1', text: 'Allow Claude to use your Codaset account?'
    assert_selector '[data-redirect-origin]', text: page.server.base_url
    assert_selector '[data-scope]', count: 3
    assert_operator page.evaluate_script('document.documentElement.scrollWidth'), :<=, 390

    check 'Allow read access only'
    click_on 'Allow'

    assert_current_path '/up', ignore_query: true
    query = Rack::Utils.parse_query(URI.parse(page.current_url).query)
    assert_predicate query['code'], :present?
    assert_equal 'xyz', query['state']

    page.driver.with_playwright_page { it.set_viewport_size(width: 1440, height: 960) }
    visit root_path
    find('img[alt="Account menu"]').click
    click_on 'Connected apps'
    assert_selector '[data-grant] h2', text: 'Claude'
    assert_selector '[data-grant] [data-scope]', count: 1
    click_on 'Disconnect'
    assert_text 'App disconnected'
    assert_selector '[data-grant]', count: 0
  end

  private

    def authorize_url
      oauth_authorization_path(
        response_type: 'code', client_id: @client.uid, redirect_uri: @callback,
        scope: 'read cards:write comments:write', state: 'xyz',
        code_challenge: Base64.urlsafe_encode64(Digest::SHA256.digest('verifier'), padding: false),
        code_challenge_method: 'S256'
      )
    end
end
