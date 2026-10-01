# frozen_string_literal: true

require 'webmock/minitest'

# Nothing in the suite talks to real GitHub. System tests drive a browser against a local server.
WebMock.disable_net_connect!(allow_localhost: true)

# Builders and GitHub stubs for the Workroom credential broker's tests.
module BrokerTestHelper
  GITHUB_API = 'https://api.github.com'

  def broker_identity(user = users(:one), **attrs)
    GithubIdentity.create!(
      user:, github_user_id: attrs.delete(:github_user_id) || rand(1..(10**9)),
      login: 'octo', access_token: 'gho_user', access_token_expires_at: 8.hours.from_now,
      refresh_token: 'ghr_refresh', refresh_token_expires_at: 6.months.from_now, **attrs
    )
  end

  def broker_key = OpenSSL::PKey::EC.generate('prime256v1')

  def broker_jwk(key) = JWT::JWK.new(key).export.except(:kid)

  # A DPoP-shaped proof signed with `key`.
  def broker_proof(key, method:, url:, iat: Time.current.to_i, jti: SecureRandom.hex(16),
                   header: {})
    JWT.encode({ htm: method, htu: url, iat:, jti: }, key, 'ES256',
               { typ: 'dpop+jwt', jwk: broker_jwk(key) }.merge(header))
  end

  def broker_device(user = users(:one), key: broker_key, **attrs)
    jwk = broker_jwk(key)
    Device.create!(user:, name: 'Test Mac', public_jwk: jwk,
                   jwk_thumbprint: Broker::Proof.thumbprint(jwk), **attrs)
  end

  def broker_grant(device:, state: 'live', repository_id: 4242, **attrs)
    WorkroomGrant.create!(
      user: device.user, device:, workroom_id: SecureRandom.uuid, repository_id:,
      repository_full_name: 'acme/api', installation_id: 99, state:, **attrs
    )
  end

  def issue_token(grant, expires_at: 1.hour.from_now, **attrs)
    grant.issued_tokens.create!(token: "ghs_#{SecureRandom.hex(8)}", expires_at:, **attrs)
  end

  # -- Signed requests (integration tests) ------------------------------------------------------

  def broker_request(verb, path, key:, params: {}, jti: SecureRandom.hex(16),
                     iat: Time.current.to_i, headers: {})
    url = "http://www.example.com#{path.split('?').first}"
    proof = broker_proof(key, method: verb.to_s.upcase, url:, iat:, jti:)
    # GET goes as a plain query: `as: :json` would turn it into a POST with a method override.
    options = verb == :get ? {} : { as: :json }
    public_send(verb, path, params:, headers: { 'DPoP' => proof, **headers }, **options)
  end

  # -- GitHub stubs ------------------------------------------------------------------------------

  def stub_mint(installation_id: 99, repository_id: 4242, token: 'ghs_minted', status: 201,
                body: nil)
    body ||= { token:, expires_at: 1.hour.from_now.iso8601, repositories: [{ id: repository_id }] }
    stub_request(:post, "#{GITHUB_API}/app/installations/#{installation_id}/access_tokens")
      .to_return(status:, body: body.to_json, headers: json_headers)
  end

  def stub_revoke(status: 204)
    stub_request(:delete, "#{GITHUB_API}/installation/token").to_return(status:)
  end

  def stub_user_repository(repository_id: 4242, push: true, status: 200, body: nil)
    body ||= { id: repository_id, full_name: 'acme/api', permissions: { push:, pull: true } }
    stub_request(:get, "#{GITHUB_API}/repositories/#{repository_id}")
      .to_return(status:, body: body.to_json, headers: json_headers)
  end

  def stub_installation_lookup(full_name: 'acme/api', installation_id: 99, status: 200)
    stub_request(:get, "#{GITHUB_API}/repos/#{full_name}/installation")
      .to_return(status:, body: { id: installation_id }.to_json, headers: json_headers)
  end

  def github_error(status, message, headers = {})
    { status:, body: { message: }.to_json, headers: json_headers.merge(headers) }
  end

  def json_headers = { 'Content-Type' => 'application/json' }
end

ActiveSupport.on_load(:active_support_test_case) { include BrokerTestHelper }
