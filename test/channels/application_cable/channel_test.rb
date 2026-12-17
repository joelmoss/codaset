# frozen_string_literal: true

require 'test_helper'

# Cable callbacks do not run through ApplicationController, so Current is empty unless something
# restores it. The consequences are all silent:
#
#   * Card#organisation_id_authorised_for_current_user returns early when Current.user is nil,
#     so the cross-tenant check does not run at all
#   * Card#transition_metadata records actor_id: nil, corrupting the audit trail
#
# These probe the base channel directly rather than through a real one, because the property is
# "every entry point restores it", not "BoardChannel happens to work".
class ApplicationCable::ChannelTest < ActionCable::Channel::TestCase
  class ProbeChannel < ApplicationCable::Channel
    class << self
      attr_accessor :on_subscribed, :on_unsubscribed, :on_action
    end

    def subscribed = self.class.on_subscribed = Current.user&.id
    def unsubscribed = self.class.on_unsubscribed = Current.user&.id
    def poke = self.class.on_action = Current.user&.id
  end

  tests ProbeChannel

  setup do
    ProbeChannel.on_subscribed = ProbeChannel.on_unsubscribed = ProbeChannel.on_action = nil
    @user = users(:one)
    @session = @user.sessions.create!
    stub_connection(current_user: @user, current_session: @session)
  end

  test 'Current.session is restored during subscribed' do
    subscribe

    assert_equal @user.id, ProbeChannel.on_subscribed
  end

  test 'Current.session is restored during unsubscribed' do
    subscribe
    unsubscribe

    assert_equal @user.id, ProbeChannel.on_unsubscribed
  end

  # The one a before_subscribe callback would miss: client-invoked actions arrive through
  # perform_action, outside the subscribe/unsubscribe lifecycle entirely.
  test 'Current.session is restored during a client-invoked action' do
    subscribe
    perform :poke

    assert_equal @user.id, ProbeChannel.on_action
  end

  test 'Current does not leak out of the channel' do
    subscribe

    assert_nil Current.session, 'Current.set must unwind after the callback'
  end

  test 'a client that missed its disconnect cannot act on the replacement' do
    subscribe
    @session.delete
    perform :poke
    assert_nil ProbeChannel.on_action
  end

  # A reset that is cancelled or fails leaves this subscription open. An action refused during
  # its drain must not reject the subscription, which would drop every later action silently.
  test 'an action refused during replacement leaves later actions working' do
    subscribe
    operator = ApplicationRecord.connection_db_config.new_connection
    Dogfood::Maintenance.replace(operator) { perform :poke }
    assert_nil ProbeChannel.on_action
    assert_not subscription.rejected?

    perform :poke
    assert_equal @user.id, ProbeChannel.on_action
  ensure
    operator&.disconnect!
  end
end
