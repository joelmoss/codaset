# frozen_string_literal: true

require 'test_helper'

class Seeds::Exporters::ShortcutTest < ActiveSupport::TestCase
  CONFIG = {
    'provider' => 'shortcut', 'workspace' => 'acme', 'shortcut_workflow' => 'Engineering',
    'organisation' => 'Acme', 'project' => 'Acme', 'owner' => 'wile',
    'people' => { 'wile' => 'wile.coyote' }, 'members' => [],
    'outcomes' => { 'Dropped' => "Won't do" }
  }.freeze

  WORKFLOWS = [
    { 'id' => 1, 'name' => 'Engineering', 'states' => [
      { 'id' => 12, 'name' => 'Doing', 'type' => 'started', 'position' => 2 },
      { 'id' => 10, 'name' => 'Inbox', 'type' => 'backlog', 'position' => 0 },
      { 'id' => 11, 'name' => 'Ready', 'type' => 'unstarted', 'position' => 1 },
      { 'id' => 13, 'name' => 'Shipped', 'type' => 'done', 'position' => 3 },
      { 'id' => 14, 'name' => 'Dropped', 'type' => 'done', 'position' => 4 }
    ] },
    { 'id' => 2, 'name' => 'Design', 'states' => [
      { 'id' => 20, 'name' => 'Inbox', 'type' => 'backlog', 'position' => 0 }
    ] }
  ].freeze

  MEMBERS = [{ 'id' => 'u1', 'profile' => { 'mention_name' => 'wile' } },
             { 'id' => 'u2', 'profile' => { 'mention_name' => 'roadrunner' } }].freeze

  def story(id, state:, workflow: 1, completed: false, archived: false, owners: [])
    { 'id' => id, 'app_url' => "https://app.shortcut.com/acme/story/#{id}", 'name' => "Story #{id}",
      'description' => '', 'story_type' => 'bug', 'workflow_id' => workflow,
      'workflow_state_id' => state, 'completed' => completed, 'archived' => archived,
      'completed_at' => completed ? '2026-01-03T00:00:00Z' : nil,
      'updated_at' => '2026-01-02T00:00:00Z', 'created_at' => '2026-01-01T00:00:00Z',
      'requested_by_id' => 'u1', 'owner_ids' => owners, 'custom_fields' => [] }
  end

  def export(*stories)
    Seeds::Exporters::Shortcut.new(CONFIG)
                              .export('workflows' => WORKFLOWS, 'members' => MEMBERS,
                                      'stories' => stories)
  end

  ENGINEERING = ['Triage', 'Planning/Spec', 'Ready for Development', 'In Development', 'Paused',
                 'Ready for Review', 'Complete', 'In Prod!'].freeze
  EVERYONE = ['Unstarted', 'Started', 'Ready for Review', 'Done', 'Cancelled'].freeze

  def workflow(id, name, names)
    states = names.each_with_index.map do |state, position|
      type = case state
             when 'Triage', 'Planning/Spec' then 'backlog'
             when 'Ready for Development', 'Unstarted' then 'unstarted'
             when 'Complete', 'In Prod!', 'Done', 'Cancelled' then 'done'
             else 'started'
             end
      { 'id' => (id * 10) + position, 'name' => state, 'position' => position, 'type' => type }
    end
    { 'id' => id, 'name' => name, 'states' => states.reverse }
  end

  FIELDS = [
    { 'name' => 'Product Area', 'id' => 'product' },
    { 'name' => 'Technical Area', 'id' => 'tech', 'values' => [
      { 'id' => 'a', 'value' => 'Hue' }, { 'id' => 'b', 'value' => 'Oscar' },
      { 'id' => 'c', 'value' => 'Ernie' }, { 'id' => 'd', 'value' => 'Bert' },
      { 'id' => 'f', 'value' => 'London Site' }, { 'id' => 'g', 'value' => 'Helpscout' },
      { 'id' => 'e', 'value' => 'Other' }
    ] }
  ].freeze

  def snapshot(name, *stories, members: MEMBERS)
    config = Seeds::Exporters.snapshot_sources.fetch("harley_therapy_#{name}")
    config['workspace'] = 'acme'
    Seeds::Exporters::Shortcut.new(config).export(
      'workflows' => [workflow(1, 'Engineering', ENGINEERING), workflow(2, 'Everyone', EVERYONE)],
      'members' => members, 'stories' => stories, 'custom_fields' => FIELDS
    )
  end

  # Only allow the two search reads (one is a POST) and workspace definitions.
  class Connection
    attr_reader :stories, :workflows, :queries, :pages
    attr_accessor :change, :failures

    def initialize(workflows, stories)
      @workflows = workflows
      @stories = stories
      @queries = []
      @pages = []
    end

    def request(request)
      if (failure = failures&.shift)
        raise failure if failure.is_a?(Exception)

        return failure
      end
      path, params = request.path.split('?')
      data = case [request.method, path]
             when ['GET', '/api/v3/member'] then { 'workspace2' => { 'url_slug' => 'acme' } }
             when ['GET', '/api/v3/workflows'] then workflows.deep_dup
             when ['GET', '/api/v3/members'] then MEMBERS
             when ['GET', '/api/v3/custom-fields'] then FIELDS.deep_dup
             when ['GET', '/api/v3/search/stories'] then page(URI.decode_www_form(params).to_h)
             when ['POST', '/api/v3/stories/search']
               query = JSON.parse(request.body).except('includes_description')
               queries << query.values_at('workflow_state_id', 'archived')
               stories.select { it.slice('workflow_state_id', 'archived') == query }.map do |item|
                 item.except('comments', 'tasks', 'pull_requests')
                     .merge('comment_ids' => item.fetch('comments').pluck('id'),
                            'task_ids' => item.fetch('tasks').pluck('id'))
               end
             else
               match = %r{\A/api/v3/stories/(\d+)\z}.match(path)
               raise 'Unexpected Shortcut request' if request.method != 'GET' || !match

               stories.find { it.fetch('id') == match[1].to_i }
             end
      change&.call(path, data)
      # Shortcut's v3 reference answers the story search POST with 201 Created.
      response = if request.method == 'POST'
                   Net::HTTPCreated.new('1.1', '201', 'Created')
                 else
                   Net::HTTPOK.new('1.1', '200', 'OK')
                 end
      response.tap { it.define_singleton_method(:body) { data.to_json } }
    end

    def page(params)
      pages << params
      raise 'Expected full stories' if params.fetch('detail') != 'full'

      archive, dates = params.fetch('query').split(' created:')
      archived = { 'is:archived' => true, '!is:archived' => false }.fetch(archive)
      matches = stories.select { it.fetch('archived') == archived }
      if dates
        first, last = dates.split('..')
        matches.select! { it.fetch('created_at')[0, 10].between?(first, last) }
      end
      offset = params.fetch('next', '0').to_i
      size = matches.size > 10 ? 250 : 1
      if offset + size < [matches.size, 1000].min
        query = URI.encode_www_form(params.merge('next' => offset + size))
        path = "/api/v3/search/stories?#{query}"
      end
      { 'total' => matches.size, 'data' => matches.slice(offset, size).deep_dup, 'next' => path }
    end
  end

  def provider(*stories)
    workflows = [workflow(1, 'Engineering', ENGINEERING), workflow(2, 'Everyone', EVERYONE)]
    workflows.flat_map { it['states'] }.each do |state|
      state['num_stories'] = stories.count do |item|
        item['workflow_state_id'] == state['id'] && !item['archived']
      end
    end
    defaults = { 'comments' => [], 'tasks' => [], 'pull_requests' => [] }
    Connection.new(workflows, stories.map { defaults.merge(it) })
  end

  def fetch_snapshot(connection, **)
    sources = Seeds::Exporters.snapshot_sources.select { |_, config| config['provider'] == 'shortcut' }
    sources.each_value { it['workspace'] = 'acme' }
    Seeds::Exporters::Shortcut.snapshot(sources:, connection:, token: 'synthetic', **)
  end

  test 'reconciles full search pages against every source state before mapping closure' do
    comment = { 'id' => 5, 'text' => 'Reply', 'parent_id' => 4, 'story_id' => 1,
                'created_at' => '2026-01-01T00:00:00Z' }
    complete = story(1, state: 16, completed: true).merge('comments' => [comment])
    archived = story(2, state: 21, workflow: 2, archived: true)
    connection = provider(complete, archived, story(3, state: 22, workflow: 2))
    exports = fetch_snapshot(connection)
    states = (10..17).to_a + (20..24).to_a
    assert_equal states.product([false, true]).to_set, connection.queries.to_set
    assert_equal 3, connection.pages.size
    ticket = exports.fetch('harley_therapy_engineering')[:tickets].sole
    assert_equal [true, nil], ticket.values_at(:completed, :outcome)
    assert_equal 'Reply', ticket[:comments].sole[:body]
    others = exports.fetch('harley_therapy_everyone')[:tickets]
    assert_equal([[2, false, "Won't do"], [3, false, nil]],
                 others.map { it.values_at(:external_id, :completed, :outcome) })
  end

  test 'keeps metadata reported by both inventories when full pages omit it' do
    metadata = {
      'estimate' => 3, 'labels' => [{ 'id' => 7, 'name' => 'Billing' }], 'label_ids' => [7],
      'story_links' => [{ 'verb' => 'blocks', 'object_id' => 42 }],
      'blocked' => false, 'blocker' => true, 'previous_iteration_ids' => [4],
      'completed_at_override' => nil
    }
    connection = provider(story(1, state: 13).merge(metadata))
    connection.change = lambda do |path, page|
      next if path != '/api/v3/search/stories' || page['data'].empty?

      row = page['data'].sole
      row.except!(*metadata.keys)
      row['pull_requests'] = [{ 'number' => 11 }]
    end
    data = fetch_snapshot(connection).fetch('harley_therapy_engineering')
    ticket = data[:tickets].sole.deep_stringify_keys
    assert_equal metadata, ticket.slice(*metadata.keys)
    assert_equal [{ 'number' => 11 }], ticket['pull_requests']
  end

  test 'keeps metadata available only in full detail and rejects contradictory reads' do
    link = { 'verb' => 'relates to', 'object_id' => 2 }
    item = story(1, state: 13).merge('estimate' => 3, 'labels' => [{ 'id' => 7 }],
                                     'story_links' => [link])
    connection = provider(item)
    connection.change = lambda do |path, rows|
      rows.first.delete('estimate') if path == '/api/v3/stories/search' && rows.any?
    end
    data = fetch_snapshot(connection).fetch('harley_therapy_engineering')
    assert_equal 3, data[:tickets].sole[:estimate]

    { 'estimate' => nil, 'labels' => [], 'story_links' => [{ 'verb' => 'blocks' }],
      'completed_at' => '2026-01-01T00:00:00Z', 'name' => 'Renamed',
      'description' => 'Edited', 'task_ids' => [5], 'comment_ids' => [6] }.each do |field, value|
      connection = provider(item)
      connection.change = lambda do |path, page|
        next if path != '/api/v3/search/stories' || page['data'].empty?

        page['data'].sole[field] = value
      end
      assert_raises(ArgumentError, field) { fetch_snapshot(connection) }
    end
  end

  test 'rejects incomplete labels and metadata that changed during the export' do
    item = story(1, state: 13).merge('label_ids' => [7], 'labels' => [{ 'id' => 7 }])
    assert_raises(ArgumentError) { fetch_snapshot(provider(item.merge('labels' => []))) }

    connection = provider(item.merge('estimate' => 2))
    connection.change = lambda do |path, page|
      next if path != '/api/v3/search/stories' || page['data'].empty?

      page['data'].sole.delete('estimate')
      connection.stories.first['estimate'] = 5
    end
    assert_raises(ArgumentError) { fetch_snapshot(connection) }
  end

  test 'even an empty snapshot requires the right workspace, workflows, states and fields' do
    assert_empty(fetch_snapshot(provider).values.flat_map { it[:tickets] })
    {
      'member' => [->(data) { data['workspace2']['url_slug'] = 'other' }],
      'workflows' => [->(data) { data.pop }, ->(data) { data.first['states'].pop },
                      ->(data) { data.last['states'].last['id'] = 10 },
                      ->(data) { data.last['states'].last['num_stories'] = 1 }],
      'custom-fields' => [->(data) { data.pop }, ->(data) { data.shift },
                          ->(data) { data.last['values'].last['id'] = 'a' }]
    }.each do |endpoint, mutations|
      mutations.each do |mutation|
        connection = provider
        connection.change = ->(path, data) { mutation.call(data) if path == "/api/v3/#{endpoint}" }
        assert_raises(ArgumentError, endpoint) { fetch_snapshot(connection) }
      end
    end
  end

  test 'rejects missing or overlapping pages and totals that disagree even when IDs match' do
    [
      ->(page) { page['total'] += 1 },
      ->(page) { page['next'] = nil },
      ->(page) { page['next'] = 'https://example.org/next' },
      ->(page) { page['data'].first['id'] = 1 if page['next'].nil? },
      ->(page) { page['total'] = 1 if page['next'].nil? }
    ].each do |mutation|
      connection = provider(story(1, state: 12), story(2, state: 14))
      connection.change = lambda do |path, page|
        mutation.call(page) if path == '/api/v3/search/stories' && page['data'].any?
      end
      assert_raises(ArgumentError) { fetch_snapshot(connection) }
    end
  end

  test 'rejects repeated IDs across workflows, wrong buckets and moves behind a read cursor' do
    item = story(1, state: 13)
    duplicate = story(1, state: 21, workflow: 2)
    assert_raises(ArgumentError) { fetch_snapshot(provider(item, duplicate)) }
    assert_raises(ArgumentError) { fetch_snapshot(provider(item.merge('workflow_id' => 2))) }

    connection = provider(item, story(2, state: 21, workflow: 2))
    connection.change = lambda do |path, page|
      next if path != '/api/v3/search/stories' || !page['next']

      # Move the first result after its page. The total and the set of IDs stay the same.
      connection.stories.first.merge!('workflow_id' => 2, 'workflow_state_id' => 22)
    end
    assert_raises(ArgumentError) { fetch_snapshot(connection) }
  end

  test 'verifies discussion and checklist IDs before filtering any replies' do
    comment = { 'id' => 5, 'text' => 'Reply', 'story_id' => 1, 'parent_id' => 3,
                'created_at' => '2026-01-01T00:00:00Z' }
    deleted = comment.merge('id' => 3, 'deleted' => true)
    item = story(1, state: 10).merge('comments' => [comment, deleted], 'tasks' => [{ 'id' => 8 }])
    item['custom_fields'] = [{ 'field_id' => 'tech', 'value_id' => 'b' }]
    [
      ->(row) { row['comments'].pop },
      ->(row) { row['comments'].first['story_id'] = 2 },
      ->(row) { row['comments'].first.delete('text') },
      ->(row) { row['comments'] << row['comments'].first },
      ->(row) { row['tasks'].clear },
      ->(row) { row.delete('description') },
      ->(row) { row.delete('custom_fields') },
      ->(row) { row.delete('pull_requests') }
    ].each do |mutation|
      connection = provider(item)
      connection.change = lambda do |path, page|
        mutation.call(page['data'].first) if path == '/api/v3/search/stories' && page['data'].any?
      end
      assert_raises(ArgumentError) { fetch_snapshot(connection) }
    end
  end

  test 'exhausts history beyond the 1000 result paging limit in disjoint date ranges' do
    stories = (1..1001).map do |id|
      day = id.odd? ? '01' : '02'
      story(id, state: 16, completed: true).merge('created_at' => "2026-01-#{day}T00:00:00Z")
    end
    data = fetch_snapshot(provider(*stories)).fetch('harley_therapy_engineering')
    assert_equal (1..1001).to_a, data[:tickets].pluck(:external_id)
  end

  test 'reads by verified story ID if a single creation date exceeds the search cap' do
    stories = (1..1001).map { story(it, state: 10, archived: true) }
    data = fetch_snapshot(provider(*stories)).fetch('harley_therapy_engineering')
    assert_equal (1..1001).to_a, data[:tickets].pluck(:external_id)
  end

  test 'bounds and reports transient retries and fails closed on persistent errors' do
    connection = provider
    throttle = Net::HTTPTooManyRequests.new('1.1', '429', 'Busy')
    throttle['Retry-After'] = '2'
    busy = Net::HTTPServiceUnavailable.new('1.1', '503', 'Busy')
    connection.failures = [throttle, busy, Net::ReadTimeout.new]
    waits = []
    _, warnings = capture_io do
      assert_equal 2, fetch_snapshot(connection, sleeper: waits.method(:<<)).size
    end
    assert_equal 2, waits.first
    assert_equal 3, warnings.lines.size
    connection.failures = [busy] * 10
    capture_io do
      assert_raises(RuntimeError) { fetch_snapshot(connection, sleeper: waits.method(:<<)) }
    end
    assert_predicate connection.failures, :any?
  end

  test 'a success other than 200 or 201 fails closed as an unexpected status' do
    connection = provider
    empty = Net::HTTPNoContent.new('1.1', '204', 'No Content')
    empty.define_singleton_method(:body) { nil }
    connection.failures = [empty]
    error = assert_raises(RuntimeError) { fetch_snapshot(connection) }
    assert_equal 'Shortcut GET member failed: 204', error.message
  end

  test 'rejects a story missing custom fields even when both inventories and detail agree' do
    item = story(1, state: 10).except('custom_fields')

    assert_raises(ArgumentError) { fetch_snapshot(provider(item)) }
  end

  test 'reads field definitions and routes only by Technical Area and its current value IDs' do
    product = { 'field_id' => 'product', 'value_id' => 'a' }
    stories = %w[d f c a b g e missing].each_with_index.map do |id, i|
      tech = { 'field_id' => 'tech', 'value_id' => id }
      story(i + 1, state: 10).merge('custom_fields' => [product, tech])
    end
    stories << story(9, state: 10).merge('name' => 'Oscar', 'custom_fields' => [product])
    stories << story(10, state: 10)
    data = fetch_snapshot(provider(*stories)).fetch('harley_therapy_engineering')
    assert_equal %w[London Platform Hue Oscar Helpscout], data[:projects]
    mapped = %w[London London Platform Hue Oscar Helpscout]
    assert_equal mapped + [nil, nil, nil, nil], data[:tickets].pluck(:project)
  end

  test 'snapshot statuses follow source order and only deployment, Done and Cancelled close' do
    engineering = snapshot(:engineering, story(1, state: 16, completed: true),
                           story(2, state: 17, completed: true))
    cancelled = story(4, state: 24, workflow: 2, completed: true).merge('completed_at' => nil)
    everyone = snapshot(:everyone, story(3, state: 23, workflow: 2, completed: true), cancelled)
    statuses = engineering[:workflow][:statuses]
    assert_equal ENGINEERING, statuses.pluck(:name)
    assert_equal %w[triage triage not_started in_progress waiting in_progress done done],
                 statuses.pluck(:category)
    assert_equal [nil, nil, nil, nil, nil, nil, nil, 'Done'], statuses.pluck(:closes)
    statuses = everyone[:workflow][:statuses]
    assert_equal EVERYONE, statuses.pluck(:name)
    assert_equal %w[not_started in_progress in_progress done done], statuses.pluck(:category)
    assert_equal [nil, nil, nil, 'Done', "Won't do"], statuses.pluck(:closes)
    complete, deployed = engineering[:tickets]
    # Complete is still open, awaiting deployment, so its completion is not a closure.
    assert_equal [nil, nil, nil], complete.values_at(:outcome, :closed_at, :source_closed_at)
    assert_equal ['Done', '2026-01-03T00:00:00Z', '2026-01-03T00:00:00Z'],
                 deployed.values_at(:outcome, :closed_at, :source_closed_at)
    assert_equal ['Done', "Won't do"], everyone[:tickets].pluck(:outcome)
    assert_nil everyone[:tickets].last[:source_closed_at]
  end

  test 'archives close in place without an inferred date or actor, keeping source metadata' do
    metadata = {
      'custom_fields' => [{ 'field_id' => 'product', 'value_id' => 'p' }],
      'labels' => [{ 'name' => 'Billing' }], 'estimate' => 2, 'epic_id' => 9, 'iteration_id' => 12,
      'parent_story_id' => 5, 'sub_task_story_ids' => [6],
      'story_links' => [{ 'verb' => 'blocks' }],
      'tasks' => [{ 'description' => 'Verify' }], 'pull_requests' => [{ 'number' => 3 }],
      'external_links' => ['https://example.org'], 'archived' => true, 'completed' => false
    }
    unfinished = story(1, state: 13).merge(metadata)
    complete = story(2, state: 16, completed: true, archived: true).merge('completed_at' => nil)
    cancelled = story(3, workflow: 2, state: 24, completed: true, archived: true)
    data = snapshot(:engineering, unfinished, complete).deep_stringify_keys
    assert_equal FIELDS, data['custom_fields']
    assert_equal metadata, data['tickets'].first.slice(*metadata.keys)
    assert_equal [nil, nil], data['tickets'].pluck('closed_at')
    cards = import(engineering: [unfinished, complete], everyone: [cancelled]).cards.order(:title)
    statuses = cards.map { it.source.initial_status }
    assert_equal ['In Development', 'Complete', 'Cancelled'], statuses
    assert_equal(["Won't do", 'Done', "Won't do"], cards.map { it.outcome.name })
    assert cards.all?(&:closed?)
    assert(cards.all? { it.closed_by.nil? })
    assert_predicate cards.first, :closed_at_unknown?
    assert_nil cards.first.source.source_closed_at
  end

  # Shortcut's v3 comments have no edited_at, so a later updated_at is the only sign of an edit.
  test 'discussion keeps replies in time order and marks a later update as an edit' do
    at = '2026-01-01T10:00:00Z'
    later = '2026-01-01T11:00:00Z'
    parent = { 'id' => 1, 'text' => 'First', 'created_at' => at, 'author_id' => 'u1',
               'updated_at' => at }
    reply = parent.merge('id' => 2, 'parent_id' => 1, 'author_id' => 'u2', 'text' => 'Reply',
                         'created_at' => '2026-01-01T09:30:00-01:00', 'updated_at' => later)
    comments = [reply, parent, reply.merge('id' => 3, 'text' => ' '),
                reply.merge('id' => 4, 'deleted' => true),
                parent.merge('id' => 5, 'edited_at' => later)]
    item = story(1, state: 12).merge('comments' => comments)
    exported = snapshot(:engineering, item)[:tickets].sole[:comments]
    assert_equal [1, 5, 2], exported.pluck(:external_id)
    assert_equal [nil, nil, 1], exported.pluck(:parent_id)
    discussion = import(engineering: [item]).cards.sole.comments.oldest_first
    assert_equal %w[First First Reply], discussion.pluck(:body)
    assert_equal [nil, nil, Time.iso8601(later)], discussion.pluck(:source_edited_at)
    assert_equal [Time.iso8601(at), Time.iso8601(later)],
                 [discussion.first, discussion.last].map(&:source_updated_at)
    assert_equal 'operator@example.org', discussion.last.author.email_address
  end

  test 'the loader rejects a truncated file or misdirected destination before replacement' do
    comment = { 'id' => 4, 'text' => 'First', 'created_at' => '2026-01-01T00:00:00Z' }
    stories = [story(1, state: 12).merge('comments' => [comment]), story(2, state: 13)]
    exports = { 'harley_therapy_everyone' => snapshot(:everyone),
                'harley_therapy_engineering' => snapshot(:engineering, *stories) }
    exports = JSON.parse(exports.to_json)
    original = exports.fetch('harley_therapy_engineering')
    assert_equal({ 'stories' => 2, 'comments' => 1 }, original.dig('source', 'counts'))
    sources = Seeds::Exporters.snapshot_sources.select { |_, config| config['provider'] == 'shortcut' }
    sources.each_value { it['workspace'] = 'acme' }
    Seeds::Source.validate_identities!(exports, sources:)
    [
      original.merge('tickets' => original['tickets'].first(1)),
      original.merge('tickets' => [original['tickets'].first.merge('comments' => []),
                                   original['tickets'].last]),
      original.merge('source' => original['source'].except('counts')),
      original.merge('organisation' => 'Other'),
      original.merge('projects' => %w[London Platform Hue]),
      original.merge('default_workflow' => 'Everyone'),
      original.merge('workflow' => original['workflow'].merge('name' => 'Everyone')),
      original.merge('project' => 'Harley Therapy')
    ].each do |bad|
      assert_raises(ArgumentError) do
        Seeds::Source.validate_identities!(exports.merge('harley_therapy_engineering' => bad),
                                           sources:)
      end
    end
  end

  def import(engineering: [], everyone: [])
    operator = User.create!(email_address: 'operator@example.org')
    access = PrivateAccess.new('PRIVATE_ACCESS_EMAILS' => operator.email_address)
    people = Seeds::Source::People.new(operator:, access:, github_login: 'operator',
                                       shortcut_member_id: 'u2')
    sources = Seeds::Exporters.snapshot_sources.select { |_, config| config['provider'] == 'shortcut' }
    sources.each_value { it['workspace'] = 'acme' }
    exports = { 'harley_therapy_everyone' => snapshot(:everyone, *everyone),
                'harley_therapy_engineering' => snapshot(:engineering, *engineering) }
    Seeds::Source.import!(JSON.parse(exports.to_json), sources:, operator:, people:)
    Organisation.find_by!(name: 'Harley Therapy')
  end

  test 'a shared workspace keeps both workflows even on empty projects and projectless cards' do
    fields = [{ 'field_id' => 'tech', 'value_id' => 'd' }]
    started = story(1, state: 21, workflow: 2, owners: %w[u1 u2])
              .merge('custom_fields' => fields, 'story_type' => 'feature')
    cancelled = story(2, state: 24, workflow: 2, completed: true).merge('story_type' => 'chore')
    organisation = import(everyone: [started, cancelled])
    workflows = organisation.workflows.order(:name).to_a
    assert_equal %w[Engineering Everyone], workflows.map(&:name)
    assert_equal %w[Helpscout Hue London Oscar Platform],
                 organisation.projects.order(:name).pluck(:name)
    organisation.projects.each do |project|
      assert_equal workflows, project.workflows.order(:name).to_a
      assert_equal workflows.first, project.default_workflow
    end
    assigned, unfiled = organisation.cards.order(:title).to_a
    assert_equal 'London', assigned.project.name
    assert_equal [workflows.last, 'feature'], [assigned.workflow, assigned.type]
    assert_equal organisation.creator, assigned.assignee
    assert_equal 'wile+u1@shortcut.invalid', assigned.creator.email_address
    assert_nil unfiled.project
    assert_equal [workflows.last, 'chore'], [unfiled.workflow, unfiled.type]
    assert_equal "Won't do", unfiled.outcome.name
  end

  test 'Engineering supports Pause and Resume and can deploy an open Complete story' do
    organisation = import(engineering: [story(1, state: 13), story(2, state: 16, completed: true)])
    actor = organisation.creator
    development, complete = organisation.cards.order(:title).to_a
    pause = Card::Actions.new(development, actor:).pauses.sole
    assert_equal 'Paused', pause.status.name
    assert_predicate Card::Move.call(card: development, actor:, to: pause.status), :ok?
    resume = Card::Actions.new(development.reload, actor:).primary
    assert_equal [:resume, 'In Development'], [resume.verb, resume.status.name]
    assert_predicate Card::Move.call(card: development, actor:, to: resume.status), :ok?

    assert_equal 'Complete', complete.source.initial_status
    assert_not_predicate complete, :closed?
    deploy = Card::Actions.new(complete, actor:).primary
    assert_equal 'In Prod!', deploy.status.name
    assert_predicate Card::Move.call(card: complete, actor:, to: deploy.status), :ok?
    assert_equal 'Done', complete.reload.outcome.name
  end

  test "mirrors the source's Shortcut workflow, its states in board order" do
    workflow = export[:workflow]

    assert_equal 'Engineering', workflow[:name]
    assert_equal([%w[Inbox triage], %w[Ready not_started], %w[Doing in_progress],
                  %w[Shipped done], %w[Dropped done]],
                 workflow[:statuses].map { it.values_at(:name, :category) })
    assert_equal ['Done', "Won't do"], workflow[:statuses].last(2).pluck(:closes)
  end

  test "exports only the stories on the source's workflow" do
    tickets = export(story(1, state: 11), story(2, state: 20, workflow: 2))[:tickets]

    assert_equal([['https://app.shortcut.com/acme/story/1', 'Ready', 'bug']],
                 tickets.map { it.values_at(:url, :status, :type) })
  end

  test 'a story and its comments retain source IDs, without claiming an archive time' do
    at = '2026-01-02T00:00:00Z'
    comment = { 'id' => 42, 'text' => 'First', 'created_at' => at, 'updated_at' => at }
    ticket = export(story(8, state: 11,
                             archived: true).merge('comments' => [comment]))[:tickets].sole
    assert_equal [8, at, nil], ticket.values_at(:external_id, :updated_at, :source_closed_at)
    assert ticket.key?(:source_closed_at)
    assert_equal [42, at], ticket[:comments].sole.values_at(:external_id, :updated_at)
  end

  test 'a completed story closes as Done, and an archived one as Won\'t do' do
    done, archived, open = export(story(1, state: 13, completed: true),
                                  story(2, state: 11, archived: true),
                                  story(3, state: 12))[:tickets]

    assert_equal ['Done', '2026-01-03T00:00:00Z'], done.values_at(:outcome, :closed_at)
    assert_equal ["Won't do", '2026-01-02T00:00:00Z'], archived.values_at(:outcome, :closed_at)
    assert_equal [nil, nil], open.values_at(:outcome, :closed_at)
  end

  test 'a story completed in a done state with its own outcome closes with that outcome' do
    ticket = export(story(1, state: 14, completed: true))[:tickets].first

    assert_equal ["Won't do", '2026-01-03T00:00:00Z'], ticket.values_at(:outcome, :closed_at)
  end

  test 'members become handles by mention name, a first owner the assignee' do
    ticket = export(story(1, state: 11, owners: %w[u2 u1]))[:tickets].first

    assert_equal %w[wile.coyote roadrunner], ticket.values_at(:author, :assignee)
  end

  test 'snapshots keep every owner ID and resolve disabled members and discussion by ID' do
    at = '2026-01-02T00:00:00Z'
    edited = '2026-01-03T00:00:00Z'
    reply = { 'id' => 2, 'author_id' => 'u2', 'text' => 'Reply', 'created_at' => at,
              'parent_id' => 1, 'updated_at' => edited }
    disabled = { 'id' => 'u2', 'disabled' => true, 'profile' => { 'mention_name' => 'former' } }
    owners = %w[u2 u1 missing]
    item = story(1, state: 11, owners:).merge('comments' => [reply])
    data = snapshot(:engineering, item, members: [MEMBERS.first, disabled]).deep_stringify_keys
    ticket = data['tickets'].sole
    assert_equal({ 'id' => 'u1', 'handle' => 'wile' }, ticket['author'])
    assert_equal owners, ticket['owners'].pluck('id')
    assert_equal({ 'id' => 'u2', 'handle' => 'former' }, ticket['owners'].first)
    assert_equal [ticket['owners'].first, 1, edited],
                 ticket['comments'].sole.values_at('author', 'parent_id', 'edited_at')
  end

  test "a story's comments, oldest first, none deleted, an integration's as shortcut's" do
    commented = story(1, state: 11).merge('comments' => [
                                            { 'id' => 3, 'author_id' => 'u2', 'text' => 'Reply',
                                              'created_at' => '2026-01-03T00:00:00Z' },
                                            { 'id' => 2, 'author_id' => 'u1', 'text' => 'First',
                                              'created_at' => '2026-01-02T00:00:00Z' },
                                            { 'id' => 4, 'author_id' => 'u1', 'text' => 'Gone',
                                              'deleted' => true,
                                              'created_at' => '2026-01-04T00:00:00Z' },
                                            { 'id' => 5, 'author_id' => nil, 'text' => 'Bot',
                                              'created_at' => '2026-01-05T00:00:00Z' }
                                          ])

    assert_equal([%w[wile.coyote First], %w[roadrunner Reply], %w[shortcut Bot]],
                 export(commented)[:tickets].first[:comments].map { it.values_at(:author, :body) })
  end
end
