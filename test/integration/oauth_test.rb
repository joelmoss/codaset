# frozen_string_literal: true

require 'test_helper'
require 'test_helpers/api_test_helper'

class OauthTest < ActionDispatch::IntegrationTest
  include ApiTestHelper

  CALLBACK = 'http://127.0.0.1:53991/callback'
  VERIFIER = 'test-verifier-' * 5
  CLI = { client_id: 'codaset-cli', redirect_uri: CALLBACK }.freeze

  setup { sign_in_as(@operator) }

  test 'MCP challenge, discovery, registration and PKCE produce a resource-bound grant' do
    post '/mcp', params: {}, as: :json
    assert_response :unauthorized
    origin = request.base_url
    metadata = "#{origin}/.well-known/oauth-protected-resource/mcp"
    assert_includes response.headers['WWW-Authenticate'], %(resource_metadata="#{metadata}")
    get metadata
    assert_equal "#{origin}/mcp", response.parsed_body.fetch('resource')
    assert_equal [origin], response.parsed_body.fetch('authorization_servers')
    get '/.well-known/oauth-authorization-server'
    assert_equal ['S256'], response.parsed_body.fetch('code_challenge_methods_supported')
    post response.parsed_body.fetch('registration_endpoint'), as: :json, params: {
      client_name: 'Editor', redirect_uris: [CALLBACK], token_endpoint_auth_method: 'none'
    }
    assert_response :created
    client = { client_id: response.parsed_body.fetch('client_id'), redirect_uri: CALLBACK }
    code = authorize(client.merge(resource: "#{origin}/mcp"))
    exchange(code, client.merge(resource: "#{origin}/api/v1"))
    assert_equal 'invalid_target', response.parsed_body['error']
    assert_match(/resource/, response.parsed_body.fetch('error_description'))
    exchange(code, client.merge(resource: "#{origin}/mcp"))
    assert_response :ok
    token = response.parsed_body
    get '/api/v1/context', headers: bearer(token)
    assert_response :unauthorized
    get '/mcp', headers: bearer(token).merge('Origin' => 'https://elsewhere.example')
    assert_response :forbidden
    post '/mcp', params: { jsonrpc: '2.0', method: 'tools/list', id: 1 }, as: :json,
                 headers: bearer(token).merge('Accept' => 'application/json, text/event-stream')
    assert_response :ok
    assert_includes response.parsed_body.dig('result', 'tools').pluck('name'), 'get_context'
    post '/oauth/revoke', params: { client_id: client[:client_id], token: token['refresh_token'] }
    assert_response :ok
    get '/mcp', headers: bearer(token)
    assert_response :unauthorized
  end

  test 'CLI code is single use and bound to S256 verifier, exact callback and API audience' do
    code = authorize(CLI)
    exchange(code, CLI.merge(redirect_uri: 'http://127.0.0.1:53992/callback'))
    assert_response :bad_request
    exchange(code, CLI.merge(code_verifier: 'wrong' * 10))
    assert_response :bad_request
    exchange(code, CLI)
    assert_response :ok
    token = response.parsed_body
    assert_equal 'read cards:write comments:write', token['scope']
    assert_includes response.headers['Cache-Control'], 'no-store'
    assert_not_equal token['access_token'], Doorkeeper::AccessToken.sole.token
    assert_not_equal token['refresh_token'], Doorkeeper::AccessToken.sole.refresh_token
    get '/api/v1/context', headers: bearer(token)
    assert_equal @operator.id, response.parsed_body.dig('user', 'id')
    assert_equal 'cli', response.parsed_body['client']
    get '/api/v1/context', headers: bearer(token).merge('X-Codaset-Client' => 'mcp')
    assert_equal 'mcp', response.parsed_body['client']
    get '/mcp', headers: bearer(token)
    assert_response :unauthorized
    exchange(code, CLI.merge(code_verifier: 'wrong' * 10))
    assert_response :bad_request
    get '/api/v1/context', headers: bearer(token)
    assert_response :ok

    exchange(authorize(CLI), CLI)
    other = response.parsed_body
    exchange(code, CLI)
    assert_response :bad_request
    get '/api/v1/context', headers: bearer(token)
    assert_response :unauthorized
    refresh(token)
    assert_equal 'invalid_grant', response.parsed_body['error']
    get '/api/v1/context', headers: bearer(other)
    assert_response :ok
  end

  test 'a read-only grant cannot write or expand its scopes during refresh' do
    exchange(authorize(CLI, read_only: true), CLI)
    token = response.parsed_body
    get '/api/v1/context', headers: bearer(token)
    assert_equal ['read'], response.parsed_body['scopes']
    post '/api/v1/cards', params: {}, as: :json, headers: bearer(token)
    assert_response :forbidden
    refresh(token, scope: 'read cards:write')
    assert_equal 'invalid_scope', response.parsed_body['error']
  end

  test 'refresh rotates expired access and retires the grant on refresh replay' do
    exchange(authorize(CLI), CLI)
    old = response.parsed_body
    travel 16.minutes
    get '/api/v1/context', headers: bearer(old)
    assert_response :unauthorized
    refresh(old)
    assert_response :ok
    fresh = response.parsed_body
    assert_not_equal fresh['refresh_token'], old['refresh_token']
    get '/api/v1/context', headers: bearer(fresh)
    assert_response :ok
    refresh(old)
    assert_response :bad_request
    get '/api/v1/context', headers: bearer(fresh)
    assert_response :unauthorized
  end

  test 'the switch suspends access and allowlist removal permanently retires grants' do
    exchange(authorize(CLI), CLI)
    token = response.parsed_body
    configure('PRIVATE_ACCESS' => '0')
    get '/api/v1/context', headers: bearer(token)
    assert_response :unauthorized
    refresh(token)
    assert_response :service_unavailable
    assert_equal 'temporarily_unavailable', response.parsed_body['error']
    configure
    get '/api/v1/context', headers: bearer(token)
    assert_response :ok
    configure('PRIVATE_ACCESS_EMAILS' => '')
    configure
    get '/api/v1/context', headers: bearer(token)
    assert_response :unauthorized
    refresh(token)
    assert_response :bad_request
  end

  test 'registration and consent reject untrusted destinations and unsupported grants locally' do
    %w[http://example.org/cb https://user@example.org/cb https://example.org/cb#frag].each do |uri|
      post '/oauth/register', as: :json, params: { redirect_uris: [uri] }
      assert_equal 'invalid_redirect_uri', response.parsed_body['error']
    end
    [{ code_challenge_method: 'plain' }, { redirect_uri: 'https://example.org/callback' },
     { scope: ['read'] },
     { response_type: 'token' }, { scope: 'read admin' }, { resource: 'https://elsewhere.example' }]
      .each do |invalid|
      get '/oauth/authorize', params: fields.merge(CLI).merge(invalid)
      assert_response :bad_request
      assert_nil response.location
    end
  end

  private

    def fields
      { response_type: 'code', scope: 'read cards:write comments:write', state: 'return',
        code_challenge: Base64.urlsafe_encode64(Digest::SHA256.digest(VERIFIER), padding: false),
        code_challenge_method: 'S256' }
    end

    def authorize(client, read_only: false)
      get '/oauth/authorize', params: fields.merge(client)
      assert_response :success
      payload = response.parsed_body.at_css('input[name=payload]')['value']
      access = read_only ? 'read' : 'requested'
      post '/oauth/authorize', params: { payload:, decision: 'approve', access: }
      assert_response :see_other
      Rack::Utils.parse_query(URI(response.location).query).fetch('code')
    end

    def exchange(code, client)
      fields = { grant_type: 'authorization_code', code:, code_verifier: VERIFIER }
      post '/oauth/token', params: fields.merge(client)
    end

    def refresh(token, **options)
      post '/oauth/token', params: { grant_type: 'refresh_token', client_id: CLI[:client_id],
                                     refresh_token: token.fetch('refresh_token'), **options }
    end

    def bearer(token) = { 'Authorization' => "Bearer #{token.fetch('access_token')}" }
end
