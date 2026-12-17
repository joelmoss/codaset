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
      'requested_by_id' => 'u1', 'owner_ids' => owners }
  end

  def export(*stories)
    Seeds::Exporters::Shortcut.new(CONFIG)
                              .export('workflows' => WORKFLOWS, 'members' => MEMBERS,
                                      'stories' => stories)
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
              'parent_id' => 1, 'updated_at' => edited, 'edited_at' => edited }
    disabled = { 'id' => 'u2', 'disabled' => true, 'profile' => { 'mention_name' => 'former' } }
    owners = %w[u2 u1 missing]
    item = story(1, state: 11, owners:).merge('comments' => [reply])
    config = Seeds::Exporters.snapshot_sources.fetch('harley_therapy_engineering')
    data = Seeds::Exporters::Shortcut.new(config).export(
      'workflows' => WORKFLOWS, 'members' => [MEMBERS.first, disabled], 'stories' => [item]
    ).deep_stringify_keys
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
