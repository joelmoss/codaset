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

  # Records the interleaving of "read a stream head" against "load content that will be rendered".
  #
  # Only *content* queries count. `cards#show` reads the card's organisation_id and project_id on
  # their own first, to name the streams the page depends on, and that read is not content: it
  # decides which heads to ask for. A card that moves to another project in the gap makes us read
  # the old project's head, but the card's own stream bumped for that same move, so the client
  # refetches and picks up the new set. The failure this file exists to catch is the other one —
  # rendered HTML stamped with an id newer than itself, which nothing corrects.
  def trace(&)
    events = []
    original = Sync::Stream.method(:head)
    Sync::Stream.define_singleton_method(:head) do |names|
      events << :head
      original.call(names)
    end

    subscriber = ActiveSupport::Notifications.subscribe('sql.active_record') do |*args|
      sql = args.last[:sql].to_s
      next if sql.exclude?('FROM "cards"')
      next if sql.include?('"cards"."project_id" FROM') # the stream-naming id read

      events << :cards_query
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

  test 'dashboard fragments read membership heads before results and ignore outside assignments' do
    @card.update!(assignee: users(:one))
    private_card = Card.new(title: 'Outside work', type: :feature, creator: users(:two),
                            organisation: organisations(:globex), assignee: users(:one))
    private_card.save!(validate: false)

    events = trace { get root_path(sync_fragment: 1, tab: 'assigned', group: 'project') }

    assert_response :success
    assert_equal :head, events.first
    assert response.body.start_with?('<sync-stream')
    assert_select 'sync-stream', count: 1 do |streams|
      heads = JSON.parse(streams.first['heads'])
      assert_includes heads, "cards:org:#{organisations(:acme).id}"
      assert_includes heads, "cards:org:#{organisations(:personal_one).id}"
      assert_not_includes heads, "cards:org:#{organisations(:globex).id}"
      assert_select 'details a', text: @card.title
      assert_select 'a', text: private_card.title, count: 0
    end
  end

  test 'a rolled back assignment changes neither the dashboard heads nor its results' do
    get root_path(sync_fragment: 1, layout: 'board')
    heads = css_select('sync-stream').first['heads']
    Card.transaction do
      assert_predicate Card::Assign.call(card: @card, actor: users(:one), assignee: users(:one)),
                       :ok?
      raise ActiveRecord::Rollback
    end

    get root_path(sync_fragment: 1, layout: 'board')
    assert_equal heads, css_select('sync-stream').first['heads']
    assert_select 'a', text: @card.title, count: 0
  end

  test 'show depends on the card stream plus the containers whose names it renders' do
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

    # The page renders the organisation's and project's names, so a rename of either makes it
    # stale. They get streams of their own rather than bumping every card they contain — an
    # organisation with ten thousand cards would otherwise pay ten thousand entries to change one
    # word. See Sync::Streams.
    assert_equal ["card:#{@card.id}", "children:#{@card.id}", "org:#{organisations(:acme).id}"],
                 names
  end

  test 'show adds the project stream only when the card has a project' do
    project = Project.create!(name: 'Onboarding', organisation: organisations(:acme))
    @card.update!(project:)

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

    assert_includes names, "project:#{project.id}"
  end

  test 'a card with no project depends on its own stream and its organisation' do
    orphan = Card.create!(title: 'No home', type: :feature, creator: users(:one))

    names = nil
    original = Sync::Stream.method(:head)
    Sync::Stream.define_singleton_method(:head) do |requested|
      names = requested
      original.call(requested)
    end

    begin
      get card_path(orphan)
    ensure
      Sync::Stream.define_singleton_method(:head, original)
    end

    assert_equal ["card:#{orphan.id}", "children:#{orphan.id}",
                  "org:#{organisations(:personal_one).id}"], names
  end

  # The page's heads and the channel's streams are one derivation. A stream the channel transmits
  # a head for but the fragment never held would refetch on every subscribe, and one the fragment
  # holds but the channel never streams would never be heard.
  test 'show depends on exactly the streams its channel subscribes to' do
    project = Project.create!(name: 'Board', organisation: organisations(:acme))
    @card.update!(project:)
    statuses(:acme_plan_todo).update!(card_limit: 1, card_limit_blocks: true)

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

    assert_includes names, Sync::Streams.for_occupancy(statuses(:acme_plan_todo).id, project.id)
    assert_equal Sync::Streams.for_card_page(@card.reload).sort, names.sort
  end

  # The board is not project-scoped — collection is Card.visible_to — so it depends on every org
  # the viewer belongs to, their personal one included. A viewer in two orgs listening to one of
  # them would see updates from that org only, and silence looks exactly like "nothing changed".
  test 'index depends on every org the viewer belongs to, their personal one included' do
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
    assert_includes names, "cards:org:#{organisations(:personal_two).id}"
  end

  # Every BoardChannel page shares one leader tab, so a project page may be the one holding the
  # subscription for an open dashboard. Joining an organisation signals only the viewer's personal
  # board (OrganisationMembership#sync_streams); a project page must depend on it, and on every
  # other board, or it never refetches, never sees its head keys change and never resubscribes.
  test 'project pages depend on every org board the viewer belongs to plus the project' do
    sign_in_as(users(:two)) # acme + globex
    project = Project.create!(name: 'Onboarding', organisation: organisations(:acme))

    [organisation_project_path(organisations(:acme), project),
     organisation_project_path(organisations(:acme), project, layout: 'board')].each do |path|
      names = nil
      original = Sync::Stream.method(:head)
      Sync::Stream.define_singleton_method(:head) do |requested|
        names = requested
        original.call(requested)
      end

      begin
        get path
      ensure
        Sync::Stream.define_singleton_method(:head, original)
      end

      assert_response :success
      assert_equal (Sync::Streams.for_user(users(:two)) + ["project:#{project.id}"]).sort,
                   names.sort
      assert_includes names, "cards:org:#{organisations(:personal_two).id}"
    end
  end

  # The workflow page subscribes to Sync::BoardChannel too, so it can lead for an open dashboard.
  test 'a workflow page depends on every org board the viewer belongs to' do
    sign_in_as(users(:two)) # acme + globex

    names = nil
    original = Sync::Stream.method(:head)
    Sync::Stream.define_singleton_method(:head) do |requested|
      names = requested
      original.call(requested)
    end

    begin
      get workflow_path(workflows(:acme_delivery))
    ensure
      Sync::Stream.define_singleton_method(:head, original)
    end

    assert_response :success
    assert_includes names, "cards:org:#{organisations(:acme).id}"
    assert_includes names, "cards:org:#{organisations(:globex).id}"
    assert_includes names, "cards:org:#{organisations(:personal_two).id}"
  end

  test 'actions that do not sync read no heads' do
    # Edit syncs the delete confirmation. A new card has no saved title to follow.
    events = trace { get new_card_path }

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
