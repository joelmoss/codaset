# frozen_string_literal: true

require 'test_helper'

# Guards the one rule in the sync design with no self-correcting path: the stream head must be
# read BEFORE the data it describes.
#
# Read it after, and a client can be handed old HTML stamped with a new id. It then believes it is
# current, and nothing will ever tell it otherwise — no later signal looks new to it, so it never
# refetches. The other direction is harmless: an id older than the HTML costs one redundant
# refetch.
#
# `cards#show` is the case that breaks by default, because ControllerConcerns::Crud loads
# @resource in a before_action, which runs before any filter this concern could add. These tests
# assert the ordering behaviourally, so deleting the prepended HeadBeforeData module fails here
# rather than silently in production.
class SyncFragmentTest < ActionDispatch::IntegrationTest
  setup do
    sign_in_as(users(:one))
    @card = Card.create!(title: 'Plan onboarding', type: :feature, creator: users(:one),
                         organisation: organisations(:acme))
  end

  # Records the interleaving of "read a stream head" against "query the cards table".
  def trace(&)
    events = []
    original = Sync::Stream.method(:head)
    Sync::Stream.define_singleton_method(:head) do |names|
      events << :head
      original.call(names)
    end

    subscriber = ActiveSupport::Notifications.subscribe('sql.active_record') do |*args|
      sql = args.last[:sql].to_s
      events << :cards_query if sql.include?('FROM "cards"')
    end

    yield
    events
  ensure
    Sync::Stream.define_singleton_method(:head, original)
    ActiveSupport::Notifications.unsubscribe(subscriber)
  end

  test 'show reads the head before loading the card' do
    events = trace { get card_path(@card) }

    assert_response :success
    assert_includes events, :head, 'the head was never read'
    assert_equal :head, events.first,
                 'Crud loads @resource in a before_action; the head must still be read first'
  end

  test 'index reads the head before querying the board' do
    events = trace { get cards_path(phase: 'dev') }

    assert_response :success
    assert_equal :head, events.first
  end

  test 'show depends on the card own stream' do
    names = nil
    original = Sync::Stream.method(:head)
    Sync::Stream.define_singleton_method(:head) do |requested|
      names = requested
      original.call(requested)
    end

    begin
      get card_path(@card)
    ensure
      Sync::Stream.define_singleton_method(:head, original)
    end

    assert_equal ["card:#{@card.id}"], names
  end

  # The board is not project-scoped — collection is Card.visible_to — so it depends on every org
  # the viewer belongs to plus their own orphan stream. A viewer in two orgs listening to one of
  # them would see updates from that org only, and silence looks exactly like "nothing changed".
  test 'index depends on every org the viewer belongs to, plus their orphan stream' do
    sign_in_as(users(:two)) # acme + globex

    names = nil
    original = Sync::Stream.method(:head)
    Sync::Stream.define_singleton_method(:head) do |requested|
      names = requested
      original.call(requested)
    end

    begin
      get cards_path(phase: 'dev')
    ensure
      Sync::Stream.define_singleton_method(:head, original)
    end

    assert_includes names, "cards:org:#{organisations(:acme).id}"
    assert_includes names, "cards:org:#{organisations(:globex).id}"
    assert_includes names, "cards:user:#{users(:two).id}"
  end

  test 'actions that do not sync read no heads' do
    events = trace { get edit_card_path(@card) }

    assert_response :success
    assert_not_includes events, :head
  end

  # Decision OV5-A: sync is an enhancement over a working server-rendered app, so a store outage
  # must cost live updates and nothing else.
  test 'a page still renders when the store is unreachable' do
    original = Sync::Stream.method(:head)
    Sync::Stream.define_singleton_method(:head) { |names| names.index_with { nil } }

    begin
      get card_path(@card)
      assert_response :success
    ensure
      Sync::Stream.define_singleton_method(:head, original)
    end
  end
end
