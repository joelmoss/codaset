# frozen_string_literal: true

require 'test_helper'

class ApplicationCable::ConnectionTest < ActionCable::Connection::TestCase
  include ActionCable::TestHelper

  teardown { Rails.application.config.x.access.policy = nil }

  test 'switching off access disconnects even an allowlisted client' do
    user = users(:one)
    configure(user.email_address)
    cookies.signed[:session_id] = user.sessions.create!.id
    connect

    configure(user.email_address, enabled: '0')
    assert_broadcast_on("action_cable/#{connection.connection_identifier}",
                        type: 'disconnect', reconnect: false) do
      PrivateAccess.current.apply!
    end
    assert_reject_connection { connect }
  end

  test 'removal disconnects a live session and only a fresh session can reconnect' do
    user = users(:one)
    configure(user.email_address)
    cookies.signed[:session_id] = user.sessions.create!.id
    connect
    assert_equal user, connection.current_user

    configure(users(:two).email_address)
    assert_reject_connection { connect }
    assert_broadcast_on("action_cable/#{connection.connection_identifier}",
                        type: 'disconnect', reconnect: false) do
      PrivateAccess.current.apply!
    end
    assert_reject_connection { connect }

    configure(user.email_address)
    PrivateAccess.current.apply!
    assert_reject_connection { connect }
    cookies.signed[:session_id] = user.sessions.create!.id
    connect
    assert_equal user, connection.current_user
  end

  private

    def configure(email, enabled: '1')
      Rails.application.config.x.access.policy = PrivateAccess.new(
        'PRIVATE_ACCESS' => enabled, 'PRIVATE_ACCESS_EMAILS' => email
      )
    end
end
