# frozen_string_literal: true

require 'test_helper'
require 'webmock'

class Seeds::Exporters::GithubSnapshotTest < ActiveSupport::TestCase
  include WebMock::API

  setup { WebMock.enable! }
  teardown do
    WebMock.reset!
    WebMock.disable!
  end

  def page(nodes = [], total: nodes.size, cursor: nil)
    { nodes:, totalCount: total, pageInfo: { hasNextPage: !cursor.nil?, endCursor: cursor } }
  end

  def issue(number)
    {
      __typename: 'Issue', number:, url: "https://github.com/joelmoss/workroom/issues/#{number}",
      title: "Issue #{number}", body: '[link](https://example.org)',
      state: 'OPEN', stateReason: nil,
      createdAt: '2026-01-01T00:00:00Z', updatedAt: '2026-01-03T00:00:00Z', closedAt: nil,
      author: { __typename: 'User', login: 'octo' }, assignedActors: page, labels: page,
      comments: page, parent: nil, milestone: nil, subIssues: page, blocking: page, blockedBy: page
    }
  end

  def comment(id)
    { id:, body: 'Same', author: nil, createdAt: '2026-01-02T00:00:00Z',
      updatedAt: '2026-01-03T00:00:00Z', lastEditedAt: '2026-01-02T12:00:00Z' }
  end

  def response(**fields)
    { body: { data: { repository: { nameWithOwner: 'joelmoss/workroom', **fields } } }.to_json }
  end

  def github(*responses)
    requests = []
    stub_request(:post, 'https://api.github.com/graphql')
      .with(headers: { 'Authorization' => 'Bearer synthetic' }) do |request|
        requests << JSON.parse(request.body)
        true
      end.to_return(*responses)
    requests
  end

  def export
    Seeds::Exporters::Github.new(sources.fetch('workroom'), token: 'synthetic').export
  end

  test 'reads only issues and their discussions, exhausting cursors and retaining metadata' do
    other = { url: 'https://github.com/joelmoss/niptuck/issues/5' }
    first = issue(1).merge(
      parent: other, subIssues: page([{ url: "#{other[:url]}1" }]),
      blocking: page([other]), blockedBy: page([{ url: "#{other[:url]}2" }]),
      milestone: { title: 'Alpha', url: 'https://github.com/joelmoss/workroom/milestone/1' },
      assignedActors: page(%w[zed octo].map { { __typename: 'User', login: it } }),
      labels: page([{ name: 'other' }, { name: 'idea' }]),
      comments: page([comment('C1')], total: 2, cursor: 'more comments')
    )
    requests = github(
      response(issues: page([first], total: 2, cursor: 'more issues')),
      response(issues: page([issue(3)], total: 2)),
      response(issue: { number: 1, comments: page([comment('C2')], total: 2) })
    )
    result = export
    assert_equal [1, 3], result[:tickets].pluck(:external_id)
    assert_equal({ issues: 2, comments: 2 }, result[:source][:counts])
    ticket = result[:tickets].first
    assert_equal 'joelmoss/workroom#1', ticket[:reference]
    assert_equal %w[zed octo], ticket[:owners]
    assert_equal %w[C1 C2], ticket[:comments].pluck(:external_id)
    assert_equal '2026-01-02T12:00:00Z', ticket[:comments].last[:edited_at]
    assert_equal %w[other idea], ticket[:labels]
    assert_equal 'Alpha', ticket.dig(:milestone, 'title')
    assert_equal [other[:url], ["#{other[:url]}1"], [other[:url]], ["#{other[:url]}2"]],
                 ticket.values_at(:parent, :children, :blocking, :blocked_by)
    cursors = requests.map { it.dig('variables', 'after') }
    assert_equal [nil, 'more issues', 'more comments'], cursors
    requests.each do |request|
      assert_match(/\Aquery /, request['query'])
      assert_no_match(/mutation|pullRequest/i, request['query'])
    end
    assert_match(/issues\(.*states: \[OPEN, CLOSED\]/, requests.first['query'])
    assert_equal 1, requests.last.dig('variables', 'number')
  end

  def sources
    Seeds::Exporters.snapshot_sources.select { |_, config| config['provider'] == 'github' }
  end

  test 'the configured label precedence is independent of close reason and prose' do
    records = [
      [%w[ready-for-human needs-triage needs-info idea flaky wontfix], 'OPEN', nil],
      [%w[ready-for-agent needs-triage bug enhancement], 'CLOSED', 'NOT_PLANNED'],
      [%w[ready-for-agent ready-for-human idea], 'CLOSED', 'DUPLICATE'],
      [%w[ready-for-agent enhancement], 'OPEN', 'REOPENED'],
      [[], 'OPEN', nil],
      [%w[needs-info], 'CLOSED', 'COMPLETED'],
      [[], 'CLOSED', nil]
    ].each_with_index.map do |(labels, state, reason), index|
      issue(index + 1).merge(title: 'Bug or feature?', labels: page(labels.map { { name: it } }),
                             state:, stateReason: reason)
    end
    github(response(issues: page(records)))
    expected = [
      ['Needs info', 'bug', nil], ['Needs triage', 'bug', "Won't do"],
      ['Ready for human', 'feature', 'Duplicate'], ['Ready for agent', 'feature', nil],
      ['Needs triage', 'chore', nil], ['Done', 'chore', 'Done'], ['Done', 'chore', 'Done']
    ]
    assert_equal(expected, export[:tickets].map { it.values_at(:status, :type, :outcome) })
  end

  test 'only an authenticated successful read with a reconciled zero confirms an empty repo' do
    requests = github(response(issues: page))
    assert_raises(ArgumentError) { Seeds::Exporters::Github.new(sources.fetch('workroom')).export }
    assert_empty requests
    assert_equal({ issues: 0, comments: 0 }, export[:source][:counts])
    assert_equal({ 'owner' => 'joelmoss', 'name' => 'workroom' }, requests.sole['variables'])

    [
      { status: 401, body: 'private' }, { status: 429, body: 'private' },
      { body: '{private' }, { body: { data: { repository: nil } }.to_json },
      { body: { errors: [{ message: 'private' }], data: {
        repository: { nameWithOwner: 'joelmoss/workroom', issues: page }
      } }.to_json },
      response(nameWithOwner: 'elsewhere/private', issues: page),
      response(issues: page(total: 1)), response(issues: page.except(:totalCount)),
      response(issues: page.merge(pageInfo: { hasNextPage: true, endCursor: nil }))
    ].each do |bad|
      github(bad)
      error = assert_raises(Seeds::Exporters::Github::Error) { export }
      assert_no_match(/private|synthetic/, error.message)
    end
  end

  test 'the seven repositories load into one workflow, including empty projects' do
    expected = {
      'joelmoss/workroom' => 'Workroom', 'joelmoss/niptuck' => 'Niptuck',
      'joelmoss/codaset' => 'Codaset', 'joelmoss/proscenium' => 'Proscenium',
      'joelmoss/proscenium-ui' => 'Proscenium UI', 'joelmoss/posthouse' => 'Posthouse',
      'joelmoss/posthouse-ops' => 'Posthouse Ops'
    }
    assert_equal(expected, sources.values.to_h { [it.fetch('repo'), it.fetch('project')] })
    ticket = issue(1).merge(state: 'CLOSED', stateReason: 'DUPLICATE',
                            closedAt: '2026-01-03T00:00:00Z',
                            labels: page([{ name: 'ready-for-human' }]),
                            assignedActors: page([{ __typename: 'User', login: 'octo' }]),
                            comments: page([comment('C1'), comment('C2')]))
    exports = sources.transform_values do |config|
      repo = config.fetch('repo')
      github(response(nameWithOwner: repo,
                      issues: page(repo == 'joelmoss/workroom' ? [ticket] : [])))
      Seeds::Exporters::Github.new(config, token: 'synthetic').export
    end
    operator = User.create!(email_address: 'operator@example.org')
    access = PrivateAccess.new('PRIVATE_ACCESS_EMAILS' => operator.email_address)
    people = Seeds::Source::People.new(operator:, github_login: 'octo', shortcut_member_id: 'u1',
                                       access:)
    Seeds::Source.import!(JSON.parse(exports.to_json), sources:, operator:, people:)

    org = Organisation.find_by!(name: 'Develop with Style')
    workflow = org.workflows.sole
    assert_equal 'GitHub Issues', workflow.name
    assert_equal expected.values.sort, org.projects.order(:name).pluck(:name)
    assert_equal [workflow], org.projects.map(&:default_workflow).uniq
    assert_equal 'in_progress', workflow.statuses.find_by!(name: 'In progress').category
    card = org.projects.find_by!(name: 'Workroom').cards.sole
    assert_equal 'joelmoss/workroom#1', card.source.reference
    assert_equal '[link](https://example.org)', card.description
    assert_equal operator, card.assignee
    assert_equal 'Ready for human', card.source.initial_status
    assert_equal 'Duplicate', card.outcome.name
    assert_equal %w[C1 C2], card.comments.pluck(:source_id).sort
  end

  test 'rejects malformed issues, PRs and discussion records rather than guessing data' do
    [
      issue(1).merge(__typename: 'PullRequest'), issue(1).merge(number: 2),
      issue(1).except(:stateReason), issue(1).merge(state: 'OTHER'), issue(1).except(:author),
      issue(1).merge(title: ' '), issue(1).merge(updatedAt: 'yesterday'),
      issue(1).merge(closedAt: '2026-01-02T00:00:00Z'),
      issue(1).merge(state: 'CLOSED', stateReason: 'UNKNOWN'),
      issue(1).merge(assignedActors: page([nil])), issue(1).merge(labels: page([{}])),
      issue(1).merge(blocking: page([{}])), issue(1).except(:comments),
      issue(1).merge(comments: page([comment(nil)])),
      issue(1).merge(comments: page([comment('1').merge(body: ' ')])),
      issue(1).merge(comments: page([comment('1').except(:updatedAt)]))
    ].each do |invalid|
      github(response(issues: page([invalid])))
      assert_raises(Seeds::Exporters::Github::Error) { export }
    end
  end

  test 'rejects missing, overlapping or changing pages even when the final count looks right' do
    partial = issue(1).merge(comments: page([comment('C1')], total: 2, cursor: 'next'))
    [
      [response(issues: page([issue(1), issue(1)]))],
      [response(issues: page([1, 2].map { issue(it).merge(comments: page([comment('C')])) }))],
      [response(issues: page([issue(1).merge(labels: page([{ name: 'a' }], total: 2))]))],
      [response(issues: page([issue(1)], total: 3, cursor: 'a')),
       response(issues: page([issue(2)], total: 2))],
      [response(issues: page([issue(1)], total: 3, cursor: 'a')),
       response(issues: page([issue(2)], total: 3, cursor: 'a'))],
      [response(issues: page([partial])),
       response(issue: { number: 2, comments: page([comment('C2')], total: 2) })],
      [response(issues: page([partial])), response(issue: { number: 1, comments: page(total: 2) })],
      *duplicate_nodes.map { [response(issues: page([issue(1).merge(it)]))] }
    ].each do |pages|
      github(*pages)
      assert_raises(Seeds::Exporters::Github::Error) { export }
    end
  end

  # An overlapping page with an unchanged total repeats one node and drops another.
  def duplicate_nodes
    url = { url: 'https://github.com/joelmoss/niptuck/issues/5' }
    [{ labels: page([{ name: 'bug' }, { name: 'bug' }]) },
     { assignedActors: page([{ __typename: 'User', login: 'octo' }] * 2) },
     { subIssues: page([url, url]) }, { blocking: page([url, url]) },
     { blockedBy: page([url, url]) }]
  end

  test 'comments made in the same instant are ordered by ID' do
    comments = page(%w[C3 C1 C2].map { comment(it) })
    github(response(issues: page([issue(1).merge(comments:)])))
    assert_equal %w[C1 C2 C3], export[:tickets].sole[:comments].pluck(:external_id)
  end

  test 'a programming error is raised as itself, not as an incomplete response' do
    records = Seeds::Exporters::Github::Records
    records.alias_method :original_check!, :check!
    records.define_method(:check!) { |_| nil.missing_method }
    github(response(issues: page))
    assert_raises(NoMethodError) { export }
  ensure
    records.alias_method :check!, :original_check!
    records.remove_method :original_check!
  end

  test 'the loader rejects a truncated file or misdirected project before replacement' do
    github(response(issues: page([issue(1).merge(comments: page([comment('C1')]))])))
    original = JSON.parse(export.to_json)
    source = sources.slice('workroom')
    [
      original.merge('tickets' => []),
      original.merge('tickets' => [original['tickets'].sole.merge('comments' => [])]),
      original.merge('project' => 'Other'),
      original.merge('source' => original['source'].except('counts'))
    ].each do |bad|
      assert_raises(ArgumentError) do
        Seeds::Source.validate_identities!({ 'workroom' => bad }, sources: source)
      end
    end
  end
end
