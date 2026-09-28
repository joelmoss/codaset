# frozen_string_literal: true

require 'test_helper'

class DeviceTest < ActiveSupport::TestCase
  setup { @device = broker_device }

  test 'signing a Mac out keeps its grants' do
    grant = broker_grant(device: @device)
    @device.remove!(scope: 'sign_out')

    assert_predicate @device.reload, :removed?
    assert_equal 'sign_out', @device.removed_scope
    assert_predicate grant.reload, :live?
  end

  test 'cutting a Mac off cancels its open grants and marks their tokens' do
    live = broker_grant(device: @device)
    pending = broker_grant(device: @device, state: 'pending')
    withdrawn = broker_grant(device: @device, state: 'withdrawn')
    token = issue_token(live)

    @device.remove!(scope: 'cut_off')

    assert_equal %w[cancelled device_removed], [live.reload.state, live.state_reason]
    assert_predicate pending.reload, :cancelled?
    assert_equal 'withdrawn', withdrawn.reload.state
    assert_not_nil token.reload.revoke_requested_at
  end

  test 'removing twice changes nothing' do
    @device.remove!(scope: 'sign_out')
    @device.remove!(scope: 'cut_off')

    assert_equal 'sign_out', @device.reload.removed_scope
  end

  test 'refuses an unknown scope' do
    assert_raises(ArgumentError) { @device.remove!(scope: 'stop') }
  end
end
