# frozen_string_literal: true

require 'test_helper'

class BrokerJobsTest < ActiveSupport::TestCase
  setup do
    @device = broker_device
    @identity = broker_identity(@device.user)
  end

  test 'SuspendUserGrantsJob suspends every live grant and marks their tokens' do
    live = broker_grant(device: @device)
    other = broker_grant(device: @device)
    token = issue_token(live)

    SuspendUserGrantsJob.perform_now(@device.user_id, @identity.token_generation)

    assert_equal %w[suspended sign_in], [live.reload.state, live.state_reason]
    assert_predicate other.reload, :suspended?
    assert_not_nil token.reload.revoke_requested_at
  end

  test 'SuspendUserGrantsJob does nothing once the user has signed in since' do
    grant = broker_grant(device: @device)
    stale_generation = @identity.token_generation
    @identity.store_tokens!({ access_token: 'gho_new', expires_in: 28_800 })

    SuspendUserGrantsJob.perform_now(@device.user_id, stale_generation)

    assert_predicate grant.reload, :live?
  end

  test 'SuspendUserGrantsJob stops at a sign-in that lands while it runs' do
    first = broker_grant(device: @device)
    second = broker_grant(device: @device)
    generation = @identity.token_generation
    identity_id = @identity.id
    # The first suspension's audit row stands in for a sign-in landing mid-run.
    original = BrokerEvent.method(:record!)
    BrokerEvent.define_singleton_method(:record!) do |*args, **kwargs|
      original.call(*args, **kwargs).tap do
        GithubIdentity.find(identity_id).update!(token_generation: generation + 1)
      end
    end
    begin
      SuspendUserGrantsJob.perform_now(@device.user_id, generation)
    ensure
      BrokerEvent.define_singleton_method(:record!, original)
    end

    states = [first, second].sort_by(&:id).map { it.reload.state }

    assert_equal %w[suspended live], states
  end

  test 'ResumeSuspendedGrantsJob resumes grants that still pass and withdraws the rest' do
    ok = broker_grant(device: @device, state: 'suspended', state_reason: 'sign_in',
                      repository_id: 1)
    gone = broker_grant(device: @device, state: 'suspended', state_reason: 'sign_in',
                        repository_id: 2)
    stub_user_repository(repository_id: 1, push: true)
    stub_user_repository(repository_id: 2, push: false)

    ResumeSuspendedGrantsJob.perform_now(@device.user_id, @identity.token_generation)

    assert_predicate ok.reload, :live?
    assert_predicate gone.reload, :withdrawn?
  end

  test 'ResumeSuspendedGrantsJob leaves a grant suspended when GitHub is down' do
    grant = broker_grant(device: @device, state: 'suspended', state_reason: 'sign_in')
    stub_request(:get, "#{GITHUB_API}/repositories/4242").to_return(status: 503)

    ResumeSuspendedGrantsJob.perform_now(@device.user_id, @identity.token_generation)

    assert_equal %w[suspended sign_in], [grant.reload.state, grant.state_reason]
  end

  test 'a 401 caused by our own refresh retries once with the new token' do
    grant = broker_grant(device: @device)
    calls = 0
    stub_request(:get, "#{GITHUB_API}/repositories/4242").to_return do
      calls += 1
      if calls == 1
        # Another request refreshed while this check was in flight.
        @identity.reload.store_tokens!({ access_token: 'gho_new', expires_in: 28_800 })
        github_error(401, 'Bad credentials')
      else
        { status: 200, headers: json_headers,
          body: { id: 4242, full_name: 'acme/api', permissions: { push: true } }.to_json }
      end
    end

    credentials = Broker::Access.user_token(grant)
    outcome = grant.with_lock { Broker::Access.recheck(grant, credentials) }

    assert_equal({ ok: true }, outcome)
    assert_equal 2, calls
  end

  test 'a 401 on the current token asks for a user-wide suspension' do
    grant = broker_grant(device: @device)
    stub_request(:get,
                 "#{GITHUB_API}/repositories/4242").to_return(github_error(401, 'Bad credentials'))

    credentials = Broker::Access.user_token(grant)
    outcome = grant.with_lock { Broker::Access.recheck(grant, credentials) }

    assert_equal({ suspend_user: @identity.token_generation, refuse: :sign_in_required }, outcome)
  end
end
