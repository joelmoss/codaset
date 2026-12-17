# frozen_string_literal: true

require 'test_helper'

class ApplicationCable::ConnectionTest < ActionCable::Connection::TestCase
  include ActionCable::TestHelper

  teardown { Rails.application.config.x.access.policy = nil }

  test 'even a valid session cannot reconnect during replacement' do
    user = users(:one)
    configure(user.email_address)
    cookies.signed[:session_id] = user.sessions.create!.id
    operator = ApplicationRecord.connection_db_config.new_connection
    Dogfood::Maintenance.replace(operator) do
      assert_raises(ApplicationCable::Connection::Unavailable) { connect }
    end
    connect
    assert_equal user, connection.current_user
  ensure
    operator&.disconnect!
  end

  # The replacement may roll back, and a committed one disconnects its sessions itself. A refusal
  # during the drain must leave the client retrying, not stopped until a reload.
  test 'a socket refused during replacement is closed with reconnect allowed' do
    user = users(:one)
    configure(user.email_address)
    cookies.signed[:session_id] = user.sessions.create!.id
    socket = opening_socket
    operator = ApplicationRecord.connection_db_config.new_connection
    Dogfood::Maintenance.replace(operator) { socket.send(:handle_open) }
    assert_equal [{ reason: ActionCable::INTERNAL[:disconnect_reasons][:server_restart],
                    reconnect: true }], socket.closed

    socket.closed.clear
    cookies.signed[:session_id] = 'unknown'
    socket.send(:handle_open)
    assert_equal [{ reason: ActionCable::INTERNAL[:disconnect_reasons][:unauthorized],
                    reconnect: false }], socket.closed
  ensure
    operator&.disconnect!
  end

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

    # A connection opening as the server opens one, recording how it is closed.
    def opening_socket
      socket = ApplicationCable::Connection.allocate
      socket.singleton_class.include(ActionCable::Connection::TestConnection)
      socket.send(:initialize, build_test_request(ActionCable.server.config.mount_path))
      closed = []
      websocket = Struct.new(:protocol, :alive?).new(nil, true)
      socket.define_singleton_method(:closed) { closed }
      socket.define_singleton_method(:close) { |**options| closed << options }
      socket.define_singleton_method(:websocket) { websocket }
      socket
    end

    def configure(email, enabled: '1')
      Rails.application.config.x.access.policy = PrivateAccess.new(
        'PRIVATE_ACCESS' => enabled, 'PRIVATE_ACCESS_EMAILS' => email
      )
    end
end
