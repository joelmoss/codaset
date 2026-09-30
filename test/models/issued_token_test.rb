# frozen_string_literal: true

require 'test_helper'

class IssuedTokenTest < ActiveSupport::TestCase
  include ActiveJob::TestHelper

  setup { @grant = broker_grant(device: broker_device) }

  test 'the token is encrypted at rest' do
    token = issue_token(@grant)
    raw = IssuedToken.connection.select_value(
      IssuedToken.sanitize_sql(['SELECT token FROM issued_tokens WHERE id = ?', token.id])
    )

    assert_not_includes raw, token.token
  end

  test 'revoke! calls GitHub and records revoked_at' do
    stub = stub_revoke
    token = issue_token(@grant)
    token.revoke!

    assert_requested stub
    assert_not_nil token.reload.revoked_at
  end

  test 'revoke! treats 401 as already revoked' do
    stub_revoke(status: 401)
    token = issue_token(@grant)
    token.revoke!

    assert_predicate token.reload, :revoked?
  end

  test 'revoke! raises on other failures so the job retries' do
    stub_revoke(status: 502)
    token = issue_token(@grant)

    assert_raises(GithubApp::Unavailable) { token.revoke! }
    assert_nil token.reload.revoked_at
  end

  test 'an expired token is recorded as revoked without calling GitHub' do
    token = issue_token(@grant, expires_at: 1.minute.ago)
    token.revoke!

    assert_predicate token.reload, :revoked?
  end

  test 'a revocation queued when its grant ends is not queued again by the next sweep' do
    token = issue_token(@grant)

    assert_enqueued_jobs 1, only: RevokeIssuedTokenJob do
      @grant.with_lock { @grant.transition!('cancelled', 'workroom_destroyed') }
    end
    assert_not_nil token.reload.revoke_enqueued_at
    assert_empty IssuedToken.sweep!(2.minutes.from_now)
  end

  test 'sweep! re-queues due revocations older than a minute, once per five minutes' do
    due = issue_token(@grant, revoke_requested_at: 2.minutes.ago)
    issue_token(@grant, revoke_requested_at: 10.seconds.ago)
    issue_token(@grant, revoke_requested_at: 2.minutes.ago, revoke_enqueued_at: 1.minute.ago)
    issue_token(@grant, revoke_requested_at: 2.minutes.ago, revoked_at: 1.minute.ago)
    issue_token(@grant, revoke_requested_at: 2.minutes.ago, expires_at: 1.minute.ago)

    assert_enqueued_jobs 1, only: RevokeIssuedTokenJob do
      assert_equal [due.id], IssuedToken.sweep!
    end
    assert_not_nil due.reload.revoke_enqueued_at
    assert_empty IssuedToken.sweep!
  end

  test 'a failed enqueue leaves the token for the next sweep' do
    due = issue_token(@grant, revoke_requested_at: 2.minutes.ago)
    original = RevokeIssuedTokenJob.method(:perform_later)
    RevokeIssuedTokenJob.define_singleton_method(:perform_later) { |*| raise IOError, 'redis down' }
    begin
      assert_equal [due.id], IssuedToken.sweep!
    ensure
      RevokeIssuedTokenJob.define_singleton_method(:perform_later, original)
    end

    travel 6.minutes do
      assert_equal [due.id], IssuedToken.sweep!
    end
  end

  test 'purge_expired_for! deletes only that grant’s expired tokens' do
    expired = issue_token(@grant, expires_at: 1.minute.ago)
    live = issue_token(@grant)
    IssuedToken.purge_expired_for!(@grant)

    assert_not IssuedToken.exists?(expired.id)
    assert IssuedToken.exists?(live.id)
  end

  test 'revoke_all! revokes live tokens, skips expired ones, and counts failures' do
    live = issue_token(@grant)
    already = issue_token(@grant, revoked_at: 1.minute.ago)
    expired = issue_token(@grant, expires_at: 1.minute.ago)
    stub_revoke

    assert_equal [1, 0], IssuedToken.revoke_all!
    assert_predicate live.reload, :revoked?
    assert_equal already.revoked_at.to_i, already.reload.revoked_at.to_i
    assert_nil expired.reload.revoked_at
  end

  test 'revoke_all! reports a GitHub failure' do
    issue_token(@grant)
    stub_revoke(status: 502)

    assert_equal [0, 1], IssuedToken.revoke_all!
  end
end
