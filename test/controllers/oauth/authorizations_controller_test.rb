# frozen_string_literal: true

require 'test_helper'

# The signed-in consent screen. The provider's own rules (PKCE, redirect matching, tokens) are
# tested where they live; these cover what the screen adds: sign-in continuation, what it shows,
# and that a POST can only carry fields this screen signed for this user.
class Oauth::AuthorizationsControllerTest < ActionDispatch::IntegrationTest
  CALLBACK = 'https://claude.example/callback'

  setup do
    @access = Rails.application.config.x.access
    @client = Doorkeeper::Application.create!(name: 'Claude', redirect_uri: CALLBACK,
                                              scopes: 'read cards:write comments:write',
                                              confidential: false)
  end

  teardown { @access.policy = nil }

  test 'shows the client, where it returns to, the masked account and each permission' do
    sign_in_as(users(:one))
    get oauth_authorization_path(fields)

    assert_response :success
    assert_select 'h1', text: 'Connect Claude?'
    assert_select '[data-redirect-origin]', text: 'https://claude.example'
    assert_select '[data-account]', text: 'o•••@example.com'
    assert_select '[data-scope]', count: 3
    assert_select 'input[type=radio][name=access][value=read][checked]'
    assert_select 'input[type=radio][name=access][value=requested]:not([checked])'
    assert_select 'button[name=decision]', count: 2
    assert_select "a[href='#{oauth_connections_path}']"
    assert_includes response.headers['Cache-Control'], 'no-store'
    assert_equal 'DENY', response.headers['X-Frame-Options']
  end

  test 'a read-only request offers no read-only choice' do
    sign_in_as(users(:one))
    get oauth_authorization_path(fields(scope: 'read'))

    assert_select '[data-scope]', count: 1
    assert_select 'input[name=access]', count: 0
    assert_select 'h2', text: 'Read only'
  end

  test 'under private access a signed-out GET signs in and comes back to the consent screen' do
    @access.policy = PrivateAccess.new('PRIVATE_ACCESS' => '1',
                                       'PRIVATE_ACCESS_EMAILS' => users(:one).email_address)
    get oauth_authorization_path(fields)
    assert_redirected_to new_session_path
    authorize_url = request.url

    otp = OneTimePasscode.create!(email_address: users(:one).email_address,
                                  code_digest: BCrypt::Password.create(SecureRandom.hex),
                                  expires_at: 15.minutes.from_now, ip_address: '127.0.0.1',
                                  user_agent: 'test')
    get magic_session_path(token: otp.generate_token_for(:magic_link))
    assert_redirected_to authorize_url

    follow_redirect!
    assert_response :success
    assert_select 'h1', text: /Connect Claude/
  end

  test 'signed out, private access hides the screen when sign-in is off and refuses a POST' do
    @access.policy = PrivateAccess.new('PRIVATE_ACCESS' => '0',
                                       'PRIVATE_ACCESS_EMAILS' => users(:one).email_address)
    get oauth_authorization_path(fields)
    assert_response :not_found

    @access.policy = PrivateAccess.new('PRIVATE_ACCESS' => '1',
                                       'PRIVATE_ACCESS_EMAILS' => users(:one).email_address)
    post oauth_authorization_path, params: { payload: 'x', decision: 'approve' }
    assert_response :not_found
  end

  test 'allowing returns to the client with a code and its state' do
    sign_in_as(users(:one))

    post oauth_authorization_path,
         params: { payload: consent_payload, decision: 'approve', access: 'requested' }

    assert_response :see_other
    location = URI.parse(response.location)
    query = Rack::Utils.parse_query(location.query)
    assert_equal CALLBACK, "#{location.scheme}://#{location.host}#{location.path}"
    assert_predicate query['code'], :present?
    assert_equal 'xyz', query['state']
    assert_equal %w[read cards:write comments:write], connection_scopes
  end

  test 'allowing read access only grants read alone' do
    sign_in_as(users(:one))

    post oauth_authorization_path,
         params: { payload: consent_payload, decision: 'approve', access: 'read' }

    assert_response :see_other
    assert_equal %w[read], connection_scopes
  end

  test 'missing selection never grants write access' do
    sign_in_as(users(:one))
    post oauth_authorization_path, params: { payload: consent_payload, decision: 'approve' }
    assert_equal ['read'], connection_scopes
  end

  test 'a request for comments never offers card edits' do
    sign_in_as(users(:one))
    get oauth_authorization_path(fields(scope: 'read comments:write'))
    assert_select 'label', text: /Read and comment/
    assert_select '[data-scope="cards:write"]', count: 0
  end

  test 'denying returns to the client with access_denied and grants nothing' do
    sign_in_as(users(:one))

    post oauth_authorization_path, params: { payload: consent_payload, decision: 'deny' }

    assert_response :see_other
    query = Rack::Utils.parse_query(URI.parse(response.location).query)
    assert_equal 'access_denied', query['error']
    assert_equal 'xyz', query['state']
    assert_empty Oauth::Grant.for_user(users(:one)).to_a
  end

  test "an unsigned, altered or other user's payload is refused without a redirect" do
    sign_in_as(users(:two))
    theirs = consent_payload
    sign_out
    sign_in_as(users(:one))

    [{ payload: theirs }, { payload: "#{consent_payload}x" }, fields.merge(payload: '')]
      .each do |params|
        post oauth_authorization_path, params: params.merge(decision: 'approve')

        assert_response :bad_request
        assert_nil response.location
      end

    post oauth_authorization_path, params: { payload: consent_payload, decision: 'maybe' }
    assert_response :bad_request
    assert_empty Oauth::Grant.for_user(users(:one)).to_a
  end

  test 'an unknown client or unregistered redirect gets a 400 rather than a redirect' do
    sign_in_as(users(:one))

    [{ client_id: 'nobody' }, { redirect_uri: 'https://evil.example/callback' }].each do |bad|
      get oauth_authorization_path(fields(**bad))

      assert_response :bad_request
      assert_nil response.location
      assert_select 'h1', text: 'Could not connect this app'
    end
  end

  private

    def fields(**overrides)
      { response_type: 'code', client_id: @client.uid, redirect_uri: CALLBACK,
        scope: 'read cards:write comments:write', state: 'xyz',
        code_challenge: Base64.urlsafe_encode64(Digest::SHA256.digest('verifier'), padding: false),
        code_challenge_method: 'S256', resource: 'http://www.example.com/mcp' }.merge(overrides)
    end

    # The payload as the consent form carries it, signed for whoever is signed in.
    def consent_payload
      get oauth_authorization_path(fields)
      assert_response :success
      css_select('input[name=payload]').first['value']
    end

    def connection_scopes
      Oauth::Grant.for_user(users(:one)).to_a.sole.scopes
    end
end
