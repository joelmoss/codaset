# frozen_string_literal: true

require 'test_helper'

class SessionTest < ActiveSupport::TestCase
  # Signing out and boot-time revocation have committed by the time they disconnect, so a
  # publish that fails is reported, never raised. Dogfood::Reset counts it with the strict form.
  test 'a disconnect that cannot be published is reported by the best-effort form only' do
    session = Session.create!(user: User.create!(email_address: 'local@example.org'))
    pubsub = ActionCable.server.pubsub
    pubsub.define_singleton_method(:broadcast) { |*| raise Redis::CannotConnectError, 'down' }

    assert_error_reported(Redis::CannotConnectError) { session.disconnect_clients }
    assert_raises(Redis::CannotConnectError) { session.disconnect_clients! }
  ensure
    pubsub.singleton_class.remove_method(:broadcast)
  end

  test 'signing out with private access commits the deletion when the disconnect fails' do
    Rails.application.config.x.access.policy = PrivateAccess.new(
      'PRIVATE_ACCESS' => '1', 'PRIVATE_ACCESS_EMAILS' => 'local@example.org'
    )
    session = Session.create!(user: User.create!(email_address: 'local@example.org'))
    pubsub = ActionCable.server.pubsub
    pubsub.define_singleton_method(:broadcast) { |*| raise Redis::CannotConnectError, 'down' }

    assert_error_reported(Redis::CannotConnectError) { session.destroy! }
    assert_not Session.exists?(session.id)
  ensure
    pubsub.singleton_class.remove_method(:broadcast)
    Rails.application.config.x.access.policy = nil
  end
end
