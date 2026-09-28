# frozen_string_literal: true

require 'test_helper'

class GithubAppTest < ActiveSupport::TestCase
  MINT_URL = "#{BrokerTestHelper::GITHUB_API}/app/installations/99/access_tokens".freeze
  REPO_URL = "#{BrokerTestHelper::GITHUB_API}/repositories/4242".freeze

  test 'installation_id_for finds the installation as the App' do
    stub_installation_lookup(installation_id: 7)

    assert_equal 7, GithubApp.installation_id_for('acme/api')
    assert_requested(:get, "#{GITHUB_API}/repos/acme/api/installation") do |request|
      request.headers['Authorization'].start_with?('Bearer ')
    end
  end

  test 'installation_token is scoped to the repository with contents and workflows write' do
    stub_mint(token: 'ghs_abc')

    token = GithubApp.installation_token(99, 4242)

    assert_equal 'ghs_abc', token.token
    assert_in_delta 1.hour.from_now, token.expires_at, 5
    assert_requested(:post, MINT_URL) do |request|
      JSON.parse(request.body) == { 'repository_ids' => [4242],
                                    'permissions' => { 'contents' => 'write',
                                                       'workflows' => 'write' } }
    end
  end

  test 'a token scoped to another repository fails closed' do
    stub_mint(body: { token: 'x', expires_at: 1.hour.from_now.iso8601,
                      repositories: [{ id: 1 }] })

    assert_raises(GithubApp::Unavailable) { GithubApp.installation_token(99, 4242) }
  end

  test 'coverage asks for a metadata token and revokes it' do
    stub_mint(token: 'ghs_trial')
    stub_revoke

    assert_equal :covered, GithubApp.coverage(99, 4242)
    assert_requested(:post, MINT_URL) do |request|
      JSON.parse(request.body)['permissions'] == { 'metadata' => 'read' }
    end
    assert_requested(:delete, "#{GITHUB_API}/installation/token") do |request|
      request.headers['Authorization'] == 'token ghs_trial'
    end
  end

  test 'coverage reads only the repository-access 422 as not covered' do
    stub_request(:post, %r{/app/installations/99/access_tokens}).to_return(
      github_error(422, 'There is at least one repository that does not exist or is not ' \
                        'accessible to the parent installation.')
    )

    assert_equal :not_covered, GithubApp.coverage(99, 4242)
  end

  test 'any other 422 is transient' do
    stub_request(:post, %r{/access_tokens}).to_return(github_error(422, 'Validation Failed'))

    assert_raises(GithubApp::Unavailable) { GithubApp.coverage(99, 4242) }
  end

  test 'coverage answers app_gone when the installation no longer exists' do
    stub_request(:post, %r{/access_tokens}).to_return(github_error(404, 'Not Found'))

    assert_equal :app_gone, GithubApp.coverage(99, 4242)
  end

  test 'revoking an already revoked token counts as done' do
    stub_revoke(status: 401)

    assert GithubApp.revoke_installation_token('ghs_dead')
  end

  test 'user_repository reads push by repository ID' do
    stub_user_repository(push: false)

    assert_equal({ id: 4242, full_name: 'acme/api', push: false, pull: true },
                 GithubApp.user_repository('gho_user', 4242))
  end

  test 'a repository answer for a different ID fails closed' do
    stub_user_repository(body: { id: 1, full_name: 'other/repo', permissions: { push: true } })

    assert_raises(GithubApp::Unavailable) { GithubApp.user_repository('gho_user', 4242) }
  end

  {
    401 => [GithubApp::Unauthorized, 'Bad credentials', {}],
    403 => [GithubApp::SamlProtected, 'Resource protected by organization SAML enforcement.', {}],
    404 => [GithubApp::NotFound, 'Not Found', {}],
    429 => [GithubApp::RateLimited, 'API rate limit exceeded', {}],
    500 => [GithubApp::Unavailable, 'Server Error', {}]
  }.each do |status, (error, message, headers)|
    test "translates #{status} #{message}" do
      stub_request(:get, REPO_URL).to_return(github_error(status, message, headers))

      assert_raises(error) { GithubApp.user_repository('gho_user', 4242) }
    end
  end

  test 'translates an IP allow list 403' do
    message = 'Although you appear to have the correct authorization credentials, the `acme` ' \
              'organization has an IP allow list enabled'
    stub_request(:get, REPO_URL).to_return(github_error(403, message))

    assert_raises(GithubApp::IpAllowList) { GithubApp.user_repository('gho_user', 4242) }
  end

  test 'translates a timeout' do
    stub_request(:get, REPO_URL).to_timeout

    assert_raises(GithubApp::Unavailable) { GithubApp.user_repository('gho_user', 4242) }
  end

  test 'user_profile returns the verified primary email only' do
    stub_request(:get, "#{GITHUB_API}/user")
      .to_return(body: { id: 5, login: 'octo' }.to_json, headers: json_headers)
    stub_request(:get, "#{GITHUB_API}/user/emails").to_return(
      body: [{ email: 'a@x.test', primary: true, verified: false },
             { email: 'b@x.test', primary: false, verified: true }].to_json,
      headers: json_headers
    )

    assert_equal({ id: 5, login: 'octo', email: nil }, GithubApp.user_profile('gho_user'))
  end

  test 'refresh raises RefreshRejected for bad_refresh_token' do
    stub_request(:post, 'https://github.com/login/oauth/access_token')
      .to_return(body: { error: 'bad_refresh_token' }.to_json, headers: json_headers)

    assert_raises(GithubApp::RefreshRejected) { GithubApp.refresh('ghr_old') }
  end

  test 'user_token_for returns a fresh token without calling GitHub' do
    identity = broker_identity

    assert_equal 'gho_user', GithubApp.user_token_for(identity)
  end

  test 'user_token_for refreshes a stale token, stores the new pair and bumps the generation' do
    identity = broker_identity(access_token_expires_at: 1.minute.from_now)
    stub_request(:post, 'https://github.com/login/oauth/access_token').to_return(
      body: { access_token: 'gho_new', expires_in: 28_800, refresh_token: 'ghr_new',
              refresh_token_expires_in: 15_897_600 }.to_json,
      headers: json_headers
    )

    assert_equal 'gho_new', GithubApp.user_token_for(identity)
    identity.reload

    assert_equal 'ghr_new', identity.refresh_token
    assert_equal 1, identity.token_generation
  end

  test 'user_token_for refuses when no refresh token is usable' do
    identity = broker_identity(access_token_expires_at: 1.minute.ago,
                               refresh_token_expires_at: 1.day.ago)

    assert_raises(GithubApp::RefreshRejected) { GithubApp.user_token_for(identity) }
  end

  test 'app_jwt is an RS256 assertion issued by the client ID' do
    key = OpenSSL::PKey::RSA.new(Broker.github_app[:private_key])
    payload, header = JWT.decode(GithubApp.app_jwt, key.public_key, true, algorithm: 'RS256')

    assert_equal 'RS256', header['alg']
    assert_equal 'Iv1.testclientid', payload['iss']
  end
end
