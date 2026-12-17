# frozen_string_literal: true

require 'test_helper'

class Seeds::Exporters::GithubTest < ActiveSupport::TestCase
  CONFIG = {
    'provider' => 'github', 'repo' => 'owner/repo', 'organisation' => 'Repo', 'project' => 'Repo',
    'owner' => 'octo', 'people' => { 'octo' => 'octo.cat' }, 'members' => [],
    'workflow' => { 'name' => 'Issues' },
    'map' => {
      'status' => { 'labels' => { 'needs-info' => 'Needs info', 'ready' => 'Ready' },
                    'default' => 'Triage', 'completed' => 'Done' },
      'type' => { 'labels' => { 'bug' => 'bug', 'idea' => 'feature' }, 'default' => 'chore' },
      'outcome' => { 'COMPLETED' => 'Done', 'NOT_PLANNED' => "Won't do" }
    }
  }.freeze

  def issue(number, labels: [], state: 'OPEN', reason: nil, login: 'octo')
    { 'number' => number, 'url' => "https://github.com/owner/repo/issues/#{number}",
      'title' => "Issue #{number}", 'body' => '', 'state' => state, 'stateReason' => reason,
      'labels' => labels.map { { 'name' => it } }, 'author' => { 'login' => login },
      'assignees' => [], 'createdAt' => '2026-01-01T00:00:00Z',
      'closedAt' => state == 'CLOSED' ? '2026-01-02T00:00:00Z' : nil }
  end

  def export(*issues)
    Seeds::Exporters::Github.new(CONFIG).export(issues)[:tickets]
                            .index_by { it[:url][/\d+\z/].to_i }
  end

  test 'maps labels to a status and a type, the first in the mapping winning' do
    tickets = export(issue(1, labels: %w[ready needs-info idea bug]), issue(2))

    assert_equal ['Needs info', 'bug'], tickets[1].values_at(:status, :type)
    assert_equal %w[Triage chore], tickets[2].values_at(:status, :type)
  end

  test 'an issue and its comments keep their own identities and source timestamps' do
    at = '2026-01-03T00:00:00Z'
    comment = { 'id' => 'IC_42', 'body' => 'First', 'createdAt' => at, 'updatedAt' => at }
    ticket = export(issue(8).merge('updatedAt' => at, 'comments' => [comment])).fetch(8)
    assert_equal [8, at], ticket.values_at(:external_id, :updated_at)
    assert_equal ['IC_42', at], ticket[:comments].sole.values_at(:external_id, :updated_at)
  end

  test 'a completed issue lands in the completed status; another keeps its own' do
    tickets = export(issue(1, labels: %w[ready], state: 'CLOSED', reason: 'COMPLETED'),
                     issue(2, labels: %w[ready], state: 'CLOSED', reason: 'NOT_PLANNED'),
                     issue(3, state: 'CLOSED'))

    assert_equal %w[Done Done], tickets[1].values_at(:status, :outcome)
    assert_equal ['Ready', "Won't do"], tickets[2].values_at(:status, :outcome)
    assert_equal %w[Done Done], tickets[3].values_at(:status, :outcome)
    assert_equal '2026-01-02T00:00:00Z', tickets[1][:closed_at]
  end

  test 'logins become handles, and a login not mapped keeps its name' do
    tickets = export(issue(1), issue(2, login: 'stranger'))

    assert_equal %w[octo.cat stranger], [tickets[1][:author], tickets[2][:author]]
  end

  test 'snapshots retain all logins, distinguishing bots and missing authors' do
    config = Seeds::Exporters.snapshot_sources.fetch('workroom')
    comment = { 'id' => 'IC_1', 'author' => nil, 'body' => 'Orphan',
                'createdAt' => '2026-01-02T00:00:00Z' }
    item = issue(1).merge('author' => { 'login' => 'octo', 'is_bot' => true },
                          'assignees' => [{ 'login' => 'wile' }, { 'login' => 'octo' }],
                          'comments' => [comment])
    ticket = Seeds::Exporters::Github.new(config).export([item])[:tickets].sole

    assert_equal %w[wile octo], ticket[:owners]
    assert_equal 'octo[bot]', ticket[:author]
    assert_nil ticket[:comments].sole[:author]
  end

  test "an issue's comments, oldest first, by handle, a deleted account's as ghost's" do
    commented = issue(1).merge('comments' => [
                                 { 'author' => nil, 'body' => 'Orphan',
                                   'createdAt' => '2026-01-03T00:00:00Z' },
                                 { 'author' => { 'login' => 'octo' }, 'body' => 'First',
                                   'createdAt' => '2026-01-02T00:00:00Z' },
                                 { 'author' => { 'login' => 'octo' }, 'body' => '',
                                   'createdAt' => '2026-01-04T00:00:00Z' }
                               ])

    assert_equal([['octo.cat', 'First', '2026-01-02T00:00:00Z'], %w[ghost Orphan] +
                                                                 ['2026-01-03T00:00:00Z']],
                 export(commented)[1][:comments].map { it.values_at(:author, :body, :created_at) })
  end

  test 'an issue listed with 100 comments, all the listing gives, has them all read again' do
    listed = issue(1).merge('comments' => Array.new(100) do
      { 'author' => { 'login' => 'octo' }, 'body' => 'Listed',
        'createdAt' => '2026-01-02T00:00:00Z' }
    end)
    every = Array.new(101) do |i|
      { author: { login: 'octo' }, body: "Comment #{i}", createdAt: '2026-01-02T00:00:00Z' }.to_json
    end
    ok = Struct.new(:success?).new(true)
    # Hand-rolled, as minitest 6 has no `stub`: `gh issue list` answers the listing, `gh api` the
    # whole thread.
    original = Open3.method(:capture3)
    Open3.define_singleton_method(:capture3) do |*args|
      [args[1] == 'api' ? every.join("\n") : [listed].to_json, '', ok]
    end

    tickets = Seeds::Exporters::Github.new(CONFIG).export[:tickets]

    assert_equal 101, tickets.first[:comments].size
  ensure
    Open3.define_singleton_method(:capture3, original)
  end
end
