# frozen_string_literal: true

require 'test_helper'

class Sync::BoardChannelTest < ActionCable::Channel::TestCase
  def connect_as(user)
    stub_connection(current_user: user, current_session: user.sessions.create!)
  end

  test 'streams every org the viewer belongs to, their personal one included' do
    connect_as(users(:two)) # acme + globex + personal
    subscribe

    assert_has_stream "cards:org:#{organisations(:acme).id}"
    assert_has_stream "cards:org:#{organisations(:globex).id}"
    assert_has_stream "cards:org:#{organisations(:personal_two).id}"
  end

  test 'a viewer in one org does not stream another org' do
    connect_as(users(:one)) # acme only
    subscribe

    assert_has_stream "cards:org:#{organisations(:acme).id}"
    assert_no_streams_for "cards:org:#{organisations(:globex).id}"
  end

  # The client cannot name a stream at all, so there is nothing to forge. Passing one is ignored.
  test 'a stream name supplied by the client is ignored' do
    connect_as(users(:one))
    subscribe(stream: "cards:org:#{organisations(:globex).id}")

    assert_no_streams_for "cards:org:#{organisations(:globex).id}"
  end

  # Nobody has no memberships: a user is created with their personal organisation, so the
  # narrowest possible board is that one stream.
  test 'a user in no shared org gets only their personal stream' do
    loner = User.create!(email_address: 'loner@example.com')
    connect_as(loner)
    subscribe

    assert_has_stream "cards:org:#{loner.personal_organisation.id}"
    assert_equal 1, subscription.streams.size
  end

  test 'transmits the current heads on subscribe' do
    Sync::Stream.append("cards:org:#{organisations(:acme).id}" => {})
    connect_as(users(:one))
    subscribe

    payload = transmissions.last
    assert_equal 'heads', payload['type']
    assert_not_nil payload['heads']["cards:org:#{organisations(:acme).id}"]
  end

  private

    def assert_no_streams_for(name)
      assert_not_includes subscription.streams, name
    end
end
