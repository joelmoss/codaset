# frozen_string_literal: true

require 'test_helper'

class WorkroomGrantTest < ActiveSupport::TestCase
  include ActiveJob::TestHelper

  setup { @device = broker_device }

  test 'create_with_code! stores only a digest of a 128-bit code' do
    grant, code = WorkroomGrant.create_with_code!(
      user: @device.user, device: @device, workroom_id: SecureRandom.uuid, repository_id: 1,
      repository_full_name: 'acme/api', installation_id: 2
    )

    assert_equal 22, code.length
    assert_equal WorkroomGrant.digest(code), grant.enrolment_code_digest
    assert_predicate grant, :pending?
    assert_in_delta 10.minutes.from_now, grant.enrolment_code_expires_at, 5
  end

  test 'ending a grant marks its unexpired tokens and enqueues their revocation after commit' do
    grant = broker_grant(device: @device)
    live = issue_token(grant)
    expired = issue_token(grant, expires_at: 1.minute.ago)

    assert_enqueued_with(job: RevokeIssuedTokenJob, args: [live.id]) do
      grant.with_lock { grant.transition!('cancelled', 'workroom_destroyed') }
    end
    assert_not_nil live.reload.revoke_requested_at
    assert_nil expired.reload.revoke_requested_at
    assert_equal 'workroom_destroyed', grant.reload.state_reason
  end

  test 'suspension also marks tokens; resuming does not' do
    grant = broker_grant(device: @device)
    token = issue_token(grant)
    grant.transition!('suspended', 'sign_in')

    assert_not_nil token.reload.revoke_requested_at

    fresh = issue_token(grant)
    grant.transition!('live')

    assert_nil fresh.reload.revoke_requested_at
  end

  test 'cancelled and withdrawn grants never move again' do
    grant = broker_grant(device: @device, state: 'withdrawn')
    grant.transition!('live')

    assert_predicate grant.reload, :withdrawn?
  end

  test 'every transition is audited' do
    grant = broker_grant(device: @device)

    assert_difference -> { BrokerEvent.where(action: 'grant.withdrawn').count } do
      grant.transition!('withdrawn', 'no_push_access')
    end
  end
end
