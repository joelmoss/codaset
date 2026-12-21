# frozen_string_literal: true

require 'application_system_test_case'
require 'mcp'

# Start with the server URL alone. Let the official client handle discovery, registration,
# PKCE and refresh. The local health endpoint stands in for the client's loopback callback.
class OauthConsentTest < ApplicationSystemTestCase
  setup do
    @user = User.create!(email_address: "consent-#{SecureRandom.hex(4)}@codaset.test")
    @access = Rails.application.config.x.access
    @access.policy = PrivateAccess.new('PRIVATE_ACCESS' => '1',
                                       'PRIVATE_ACCESS_EMAILS' => @user.email_address)
    Dataset.create!(imported_at: Time.current)
    @url = "#{page.server.base_url}/mcp"
    @oauth = provider
    @client = MCP::Client.new(transport: MCP::Client::HTTP.new(url: @url, oauth: @oauth))
  end

  teardown do
    @client&.transport&.close
    @access.policy = nil
    Doorkeeper::AccessToken.delete_all
    Doorkeeper::AccessGrant.delete_all
    Oauth::Grant.delete_all
    Doorkeeper::Application.delete_all
  end

  test 'a new MCP client signs in, renews read access and needs consent again after disconnect' do
    page.driver.with_playwright_page { it.set_viewport_size(width: 390, height: 844) }
    assert_raises(MCP::Client::OAuth::Flow::AuthorizationPendingError) { @client.connect }
    assert_current_path new_session_path

    sign_in(page, @user)

    assert_selector 'h1', text: 'Connect Editor?'
    assert_selector '[data-redirect-origin]', text: page.server.base_url
    assert_selector '[data-scope]', count: 3
    assert_operator page.evaluate_script('document.documentElement.scrollWidth'), :<=, 390

    assert_checked_field 'Read only'
    find_field('Read only').send_keys(:down)
    assert_checked_field 'Read and write'
    find_field('Read and write').send_keys(:up)
    click_on 'Allow access'

    assert_current_path '/up', ignore_query: true
    query = Rack::Utils.parse_query(URI.parse(page.current_url).query)
    MCP::Client::OAuth::Flow.new(provider: @oauth).finish!(server_url: @url, callback_params: query)
    @client.connect
    tools = @client.tools.map(&:name)
    assert_includes tools, 'get_card'
    assert_not_includes tools, 'edit_card'
    assert_equal ['read'], context.fetch('scopes')

    travel 16.minutes do
      assert_equal @user.id, context.dig('user', 'id')
      assert_equal ['read'], context.fetch('scopes')
    end

    page.driver.with_playwright_page { it.set_viewport_size(width: 1440, height: 960) }
    visit root_path
    find('img[alt="Account menu"]').click
    click_on 'Connected apps'
    assert_selector '[data-grant] h2', text: 'Editor'
    find('summary', text: 'Read only').send_keys(:enter)
    assert_selector '[data-grant] [data-scope]', count: 1
    find_button('Disconnect').send_keys(:enter)
    assert_selector 'dialog[open] button:focus', text: 'Cancel'
    assert_selector 'dialog', text: page.server.base_url
    find_button('Cancel').send_keys(:enter)
    assert_selector 'button:focus', text: 'Disconnect'
    assert_equal @user.id, context.dig('user', 'id')
    click_on 'Disconnect'
    within('dialog') { click_on 'Disconnect' }
    assert_text 'Disconnected Editor.'
    assert_selector '[data-grant]', count: 0
    assert_text 'codaset auth login'
    assert_text @url

    assert_raises(MCP::Client::OAuth::Flow::AuthorizationPendingError) { context }
    assert_selector 'h1', text: 'Connect Editor?'
  end

  test 'an invalid link keeps the recovery instructions on screen on a small phone' do
    page.driver.with_playwright_page { it.set_viewport_size(width: 320, height: 480) }
    visit new_session_path
    sign_in(page, @user)
    visit oauth_authorization_path
    assert_selector 'h1', text: 'Could not connect this app'
    link = find_link('Back to Codaset')
    assert_operator link.evaluate_script('this.getBoundingClientRect().bottom'), :<=, 480
  end

  private

    def provider
      redirect_uri = "#{page.server.base_url}/up"
      metadata = { client_name: 'Editor', redirect_uris: [redirect_uri],
                   grant_types: %w[authorization_code refresh_token], response_types: ['code'],
                   token_endpoint_auth_method: 'none' }
      MCP::Client::OAuth::Provider.new(client_metadata: metadata, redirect_uri:,
                                       redirect_handler: ->(uri) { visit uri.to_s })
    end

    def context
      @client.call_tool(name: 'get_context', arguments: {}).dig('result', 'structuredContent')
    end
end
