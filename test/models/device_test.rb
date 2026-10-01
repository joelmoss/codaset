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

  test 'names the build from the User-Agent Workroom sends' do
    {
      'Workroom/2.1.0 (release; build 4321)' => 'Workroom 2.1.0 (4321)',
      'Workroom/2.2.0-beta.1 (nightly; build 4400)' => 'Workroom Nightly 2.2.0-beta.1 (4400)',
      'Workroom/unknown (dev; build 1)' => 'Workroom Dev unknown (1)'
    }.each do |client, label|
      @device.client = client

      assert_equal label, @device.client_label, client
    end
  end

  test 'shows any other User-Agent as it came, and nothing without one' do
    @device.client = 'Workroom%20Nightly/4321 CFNetwork/3826.400.120 Darwin/25.0.0'

    assert_nil @device.build
    assert_equal @device.client, @device.client_label

    @device.client = nil

    assert_nil @device.client_label
  end

  test 'client_for keeps at most 255 characters and drops a blank header' do
    assert_equal 255, Device.client_for('x' * 300).length
    assert_nil Device.client_for('')
    assert_nil Device.client_for(nil)
  end
end
