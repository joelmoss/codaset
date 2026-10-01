# frozen_string_literal: true

require 'test_helper'

module Broker
  class AgentsControllerTest < ActionDispatch::IntegrationTest
    include ActiveJob::TestHelper

    setup do
      @device = broker_device
      broker_identity(@device.user)
      @agent_key = broker_key
    end

    def enrolled_grant(**)
      jwk = broker_jwk(@agent_key)
      broker_grant(device: @device, agent_jwk: jwk, agent_jwk_thumbprint: Proof.thumbprint(jwk), **)
    end

    def pending_grant(workroom_id: SecureRandom.uuid)
      WorkroomGrant.create_with_code!(user: @device.user, device: @device, workroom_id:,
                                      repository_id: 4242, repository_full_name: 'acme/api',
                                      installation_id: 99)
    end

    # -- Enrolment -------------------------------------------------------------------------------

    test 'an agent enrols with its code and key' do
      grant, code = pending_grant
      broker_request(:post, '/broker/enrolments', key: @agent_key,
                                                  params: { code:, workroom_id: grant.workroom_id })

      assert_response :created
      grant.reload

      assert_predicate grant, :live?
      assert_equal Proof.thumbprint(broker_jwk(@agent_key)), grant.agent_jwk_thumbprint
    end

    test 'a code works once' do
      grant, code = pending_grant
      broker_request(:post, '/broker/enrolments', key: @agent_key,
                                                  params: { code:, workroom_id: grant.workroom_id })
      broker_request(:post, '/broker/enrolments', key: broker_key,
                                                  params: { code:, workroom_id: grant.workroom_id })

      assert_response :unauthorized
      assert_equal 'invalid_code', response.parsed_body['error']
    end

    test 'a code for another workroom is refused' do
      _, code = pending_grant
      broker_request(:post, '/broker/enrolments', key: @agent_key,
                                                  params: { code:, workroom_id: SecureRandom.uuid })

      assert_response :unauthorized
    end

    test 'an expired code cancels its pending grant' do
      grant, code = pending_grant
      travel 11.minutes do
        broker_request(:post, '/broker/enrolments',
                       key: @agent_key, params: { code:, workroom_id: grant.workroom_id })
      end

      assert_response :unauthorized
      assert_equal %w[cancelled code_expired], [grant.reload.state, grant.state_reason]
    end

    # -- Minting ---------------------------------------------------------------------------------

    test 'a live grant mints a stored token after the push check' do
      grant = enrolled_grant
      stub_user_repository(push: true)
      stub_mint(token: 'ghs_new')

      broker_request(:post, '/broker/tokens', key: @agent_key)

      assert_response :success
      assert_equal 'ghs_new', response.parsed_body['token']
      assert_equal ['ghs_new'], grant.issued_tokens.map(&:token)
    end

    test 'push: false withdraws the grant and refuses' do
      grant = enrolled_grant
      stub_user_repository(push: false)

      broker_request(:post, '/broker/tokens', key: @agent_key)

      assert_response :forbidden
      assert_equal 'no_push_access', response.parsed_body['error']
      assert_predicate grant.reload, :withdrawn?
    end

    test 'a transient push-check failure keeps the last answer and mints' do
      enrolled_grant
      stub_request(:get, "#{GITHUB_API}/repositories/4242").to_return(status: 502)
      stub_mint

      broker_request(:post, '/broker/tokens', key: @agent_key)

      assert_response :success
    end

    test 'a SAML 403 keeps the last answer' do
      enrolled_grant
      stub_request(:get, "#{GITHUB_API}/repositories/4242").to_return(
        github_error(403, 'Resource protected by organization SAML enforcement.')
      )
      stub_mint

      broker_request(:post, '/broker/tokens', key: @agent_key)

      assert_response :success
    end

    test 'a 404 with the App gone suspends with app_not_installed' do
      grant = enrolled_grant
      stub_user_repository(status: 404, body: { message: 'Not Found' })
      stub_request(:post, %r{/access_tokens}).to_return(github_error(404, 'Not Found'))

      broker_request(:post, '/broker/tokens', key: @agent_key)

      assert_response :conflict
      assert_equal 'app_not_installed', response.parsed_body['error']
      assert_equal 'http://example.com/install/acme', response.parsed_body['install_url']
      assert_equal %w[suspended app_not_installed], [grant.reload.state, grant.state_reason]
    end

    test 'a 404 while the App still covers the repository withdraws' do
      grant = enrolled_grant
      stub_user_repository(status: 404, body: { message: 'Not Found' })
      stub_mint
      stub_revoke

      broker_request(:post, '/broker/tokens', key: @agent_key)

      assert_response :forbidden
      assert_predicate grant.reload, :withdrawn?
    end

    test 'a suspended app_not_installed grant recovers once the App is back' do
      grant = enrolled_grant(state: 'suspended', state_reason: 'app_not_installed')
      stub_user_repository(push: true)
      stub_mint

      broker_request(:post, '/broker/tokens', key: @agent_key)

      assert_response :success
      assert_predicate grant.reload, :live?
    end

    test 'a dead user token refuses and queues a user-wide suspension' do
      enrolled_grant
      GithubIdentity.find_by(user: @device.user).update!(access_token_expires_at: 1.minute.ago)
      stub_request(:post, 'https://github.com/login/oauth/access_token')
        .to_return(body: { error: 'bad_refresh_token' }.to_json, headers: json_headers)

      assert_enqueued_with(job: SuspendUserGrantsJob) do
        broker_request(:post, '/broker/tokens', key: @agent_key)
      end
      assert_equal 'sign_in_required', response.parsed_body['error']
    end

    test 'an IP allow list refuses without changing the grant' do
      grant = enrolled_grant
      stub_request(:get, "#{GITHUB_API}/repositories/4242").to_return(
        github_error(403, 'the `acme` organization has an IP allow list enabled')
      )

      broker_request(:post, '/broker/tokens', key: @agent_key)

      assert_equal 'ip_allow_list', response.parsed_body['error']
      assert_predicate grant.reload, :live?
    end

    test 'a mint 422 for the repository re-resolves the installation once' do
      grant = enrolled_grant
      stub_user_repository(push: true)
      stub_request(:post, "#{GITHUB_API}/app/installations/99/access_tokens").to_return(
        github_error(422, 'There is at least one repository that does not exist or is not ' \
                          'accessible to the parent installation.')
      )
      stub_installation_lookup(installation_id: 100)
      stub_mint(installation_id: 100)

      broker_request(:post, '/broker/tokens', key: @agent_key)

      assert_response :success
      assert_equal 100, grant.reload.installation_id
    end

    test 'GitHub failing the installation re-lookup answers github_unavailable' do
      enrolled_grant
      stub_user_repository(push: true)
      stub_mint(status: 404, body: { message: 'Not Found' })
      stub_request(:get, "#{GITHUB_API}/repos/acme/api/installation").to_return(status: 503)

      broker_request(:post, '/broker/tokens', key: @agent_key)

      assert_response :service_unavailable
      assert_equal 'github_unavailable', response.parsed_body['error']
    end

    test 'cancelled and withdrawn grants never mint' do
      enrolled_grant(state: 'cancelled')

      broker_request(:post, '/broker/tokens', key: @agent_key)

      assert_response :gone
    end

    test "an ended grant is refused before the user's token is refreshed" do
      enrolled_grant(state: 'withdrawn')
      @device.user.github_identity.update!(access_token_expires_at: 1.minute.ago)
      refresh = stub_request(:post, 'https://github.com/login/oauth/access_token')

      broker_request(:post, '/broker/tokens', key: @agent_key)

      assert_response :gone
      assert_not_requested refresh
    end

    test 'an unknown agent key is refused' do
      broker_request(:post, '/broker/tokens', key: broker_key)

      assert_response :unauthorized
      assert_equal 'unknown_key', response.parsed_body['error']
    end

    test 'a stale proof answers stale_proof with the server Date' do
      enrolled_grant
      broker_request(:post, '/broker/tokens', key: @agent_key, iat: 5.minutes.ago.to_i)

      assert_response :unauthorized
      assert_equal 'stale_proof', response.parsed_body['error']
      assert_predicate response.headers['Date'], :present?
    end

    test 'a replayed proof is refused' do
      enrolled_grant
      stub_user_repository(push: true)
      stub_mint
      jti = SecureRandom.hex(16)
      broker_request(:post, '/broker/tokens', key: @agent_key, jti:)
      broker_request(:post, '/broker/tokens', key: @agent_key, jti:)

      assert_response :unauthorized
      assert_equal 'invalid_proof', response.parsed_body['error']
    end

    test 'a pinned origin refuses a proof signed for the request host' do
      enrolled_grant
      Rails.configuration.x.broker_origin = 'https://codaset.dev'
      broker_request(:post, '/broker/tokens', key: @agent_key)

      assert_response :unauthorized
      assert_equal 'invalid_proof', response.parsed_body['error']
    ensure
      Rails.configuration.x.broker_origin = nil
    end

    test 'a pinned origin accepts a proof signed for it' do
      enrolled_grant
      stub_user_repository(push: true)
      stub_mint
      Rails.configuration.x.broker_origin = 'https://codaset.dev'
      proof = broker_proof(@agent_key, method: 'POST', url: 'https://codaset.dev/broker/tokens')
      post '/broker/tokens', headers: { 'DPoP' => proof }, as: :json

      assert_response :success
    ensure
      Rails.configuration.x.broker_origin = nil
    end

    test 'a missing secret answers 503 naming it' do
      original = Rails.configuration.x.github_app
      Rails.configuration.x.github_app = original.merge(private_key: nil)
      broker_request(:post, '/broker/tokens', key: @agent_key)

      assert_response :service_unavailable
      assert_equal ['github_app.private_key'], response.parsed_body['missing']
    ensure
      Rails.configuration.x.github_app = original
    end

    test 'every broker request re-queues lost revocations' do
      grant = enrolled_grant
      token = issue_token(grant, revoke_requested_at: 2.minutes.ago)

      assert_enqueued_with(job: RevokeIssuedTokenJob, args: [token.id]) do
        broker_request(:post, '/broker/tokens', key: broker_key)
      end
    end
  end
end
