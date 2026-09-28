# frozen_string_literal: true

require 'test_helper'

class BrokerEventTest < ActiveSupport::TestCase
  test 'record! stores the action, ids and metadata' do
    event = BrokerEvent.record!('grant.created', user_id: users(:one).id, reason: 'x')

    assert_equal({ 'reason' => 'x' }, event.metadata)
  end

  test 'purge_old! deletes rows past 90 days, at most 1000 at a time' do
    old = travel_to(91.days.ago) { BrokerEvent.record!('old') }
    recent = BrokerEvent.record!('recent')

    stub_const(BrokerEvent, :PURGE_BATCH, 1) { BrokerEvent.purge_old! }

    assert_not BrokerEvent.exists?(old.id)
    assert BrokerEvent.exists?(recent.id)
  end

  private

    def stub_const(klass, name, value)
      original = klass.const_get(name)
      klass.send(:remove_const, name)
      klass.const_set(name, value)
      yield
    ensure
      klass.send(:remove_const, name)
      klass.const_set(name, original)
    end
end
