# frozen_string_literal: true

require 'test_helper'

module Broker
  class GrantsControllerTest < ActionDispatch::IntegrationTest
    include ActiveJob::TestHelper

    setup do
      @key = broker_key
      @device = broker_device(key: @key)
      @identity = broker_identity(@device.user)
      @workroom_id = SecureRandom.uuid
    end

    def create_grant(repository: 'acme/api')
      broker_request(:post, '/broker/grants', key: @key,
                                              params: { repository:, workroom_id: @workroom_id })
    end

    def stub_user_repository_by_name(push: true, status: 200)
      stub_request(:get, "#{GITHUB_API}/repos/acme/api").to_return(
        status:, headers: json_headers,
        body: { id: 4242, full_name: 'acme/api', permissions: { push:, pull: true } }.to_json
      )
    end

    test 'creates a pending grant by repository ID with a one-time code' do
      stub_installation_lookup
      stub_user_repository_by_name
      stub_mint(token: 'ghs_trial')
      stub_revoke

      create_grant

      assert_response :created
      body = response.parsed_body
      grant = WorkroomGrant.find(body['grant_id'])

      assert_equal [4242, 99, 'pending'], [grant.repository_id, grant.installation_id, grant.state]
      assert_equal WorkroomGrant.digest(body['enrolment_code']), grant.enrolment_code_digest
    end

    test 'checks the App first: a missing install answers app_not_installed' do
      stub_installation_lookup(status: 404)

      create_grant

      assert_response :conflict
      assert_equal 'app_not_installed', response.parsed_body['error']
      assert_equal 'http://example.com/install/acme', response.parsed_body['install_url']
      assert_not_requested :get, "#{GITHUB_API}/repos/acme/api"
    end

    test 'a user without push access is refused' do
      stub_installation_lookup
      stub_user_repository_by_name(push: false)

      create_grant

      assert_response :forbidden
      assert_equal 'no_push_access', response.parsed_body['error']
    end

    test 'an installation that does not cover the repository ID answers app_not_installed' do
      stub_installation_lookup
      stub_user_repository_by_name
      stub_request(:post, %r{/access_tokens}).to_return(
        github_error(422, 'There is at least one repository that does not exist or is not ' \
                          'accessible to the parent installation.')
      )

      create_grant

      assert_equal 'app_not_installed', response.parsed_body['error']
    end

    test 'refuses a malformed repository or workroom ID' do
      create_grant(repository: 'not a repo')

      assert_response :bad_request

      broker_request(:post, '/broker/grants', key: @key,
                                              params: { repository: 'acme/api', workroom_id: 'x' })

      assert_response :bad_request
    end

    test 'a removed Mac is refused' do
      @device.update!(removed_at: Time.current, removed_scope: 'sign_out')

      create_grant

      assert_response :unauthorized
      assert_equal 'unknown_key', response.parsed_body['error']
    end

    test 'cancelling a grant stops it and marks its tokens' do
      grant = broker_grant(device: @device)
      token = issue_token(grant)

      broker_request(:delete, "/broker/grants/#{grant.id}", key: @key)

      assert_response :success
      assert_equal %w[cancelled workroom_destroyed], [grant.reload.state, grant.state_reason]
      assert_not_nil token.reload.revoke_requested_at
    end

    test "cannot cancel another user's grant" do
      other = broker_grant(device: broker_device(users(:two)))

      broker_request(:delete, "/broker/grants/#{other.id}", key: @key)

      assert_response :not_found
    end

    test 'base-clone token is read-only, after a read check, and not stored' do
      stub_installation_lookup
      stub_user_repository_by_name(push: false)
      stub_mint(token: 'ghs_read')

      broker_request(:post, '/broker/base-clone-tokens', key: @key,
                                                         params: { repository: 'acme/api' })

      assert_response :success
      assert_equal 'ghs_read', response.parsed_body['token']
      assert_requested(:post, "#{GITHUB_API}/app/installations/99/access_tokens") do |request|
        JSON.parse(request.body)['permissions'] == { 'contents' => 'read' }
      end
      assert_equal 0, IssuedToken.count
    end

    test 'install status: ready when covered and the user can push' do
      stub_installation_lookup
      stub_user_repository_by_name
      stub_mint
      stub_revoke

      broker_request(:get, '/broker/install-status?repository=acme/api', key: @key)

      assert_equal 'ready', response.parsed_body['status']
    end

    test 'install status: the same not_available for a repository the user cannot see' do
      stub_installation_lookup
      stub_user_repository_by_name(status: 404)
      stub_request(:get, "#{GITHUB_API}/app/installation-requests?per_page=100")
        .to_return(body: [].to_json, headers: json_headers)

      broker_request(:get, '/broker/install-status?repository=acme/api', key: @key)

      assert_equal 'not_available', response.parsed_body['status']
    end

    test "install status: the user's own pending request shows as requested; others' do not" do
      stub_installation_lookup(status: 404)
      stub_request(:get, "#{GITHUB_API}/app/installation-requests?per_page=100").to_return(
        headers: json_headers,
        body: [{ account: { login: 'acme' }, requester: { id: 1 }, created_at: 2.days.ago.iso8601 },
               { account: { login: 'Acme' }, requester: { id: @identity.github_user_id },
                 created_at: 1.day.ago.iso8601 }].to_json
      )

      broker_request(:get, '/broker/install-status?repository=acme/api', key: @key)

      assert_equal 'requested', response.parsed_body['status']
      assert_in_delta 1.day.ago, Time.zone.parse(response.parsed_body['requested_at']), 5
    end

    def request_base_clone_token
      broker_request(:post, '/broker/base-clone-tokens', key: @key,
                                                         params: { repository: 'acme/api' })
    end

    test 'creating grants does not use up the base-clone-token limit' do
      stub_installation_lookup(status: 404)

      10.times { create_grant }
      request_base_clone_token

      assert_response :conflict
    end

    test 'base-clone tokens are limited to 10 an hour per device' do
      stub_installation_lookup(status: 404)

      10.times { request_base_clone_token }
      request_base_clone_token

      assert_response :too_many_requests
    end

    test 'install status: 30 checks an hour per user' do
      30.times { Broker.install_status_limited?(@device.user) }

      broker_request(:get, '/broker/install-status?repository=acme/api', key: @key)

      assert_response :too_many_requests
    end
  end
end
