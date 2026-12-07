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
end
