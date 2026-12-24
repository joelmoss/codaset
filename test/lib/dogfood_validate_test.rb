# frozen_string_literal: true

require 'test_helper'
require 'rake'
require_relative '../test_helpers/dogfood_providers'

class DogfoodValidateTest < ActiveSupport::TestCase
  include DogfoodProviders

  test 'the standalone client recognises exactly the projects a snapshot imports' do
    sources = Seeds::Exporters.snapshot_sources.values
    github, shortcut = sources.partition { it.fetch('provider') == 'github' }
    repos = github.map { it.fetch('repo').split('/').last }
    assert_equal Dogfood::Snapshot::REPOSITORIES.sort, repos.sort
    expected = github.to_h do |source|
      [source.fetch('repo'), source.slice('provider', 'organisation', 'project')]
    end
    manifest = JSON.parse(Rails.root.join('cli/internal/api/repositories.json').read)
    shortcut.each do |source|
      projects = source.fetch('technical_areas').values.to_h do |project|
        repo = "#{source.fetch('workspace')}/#{project.downcase}"
        [repo, source.slice('provider', 'organisation').merge('project' => project)]
      end
      assert_equal expected.merge(projects), manifest
    end
  end

  test 'validates fresh sources against empty tables and keeps the current dataset usable' do
    old = Dataset.create!(imported_at: 1.day.ago)
    operator = User.create!(email_address: 'operator@example.org')
    org = Organisation.create!(name: 'Develop with Style', creator: operator)
    org.default_workflow.update!(name: 'GitHub Issues')
    @directory.join('workroom.json').write('stale')
    github
    shortcut

    output = stub_const(Seeds::Source, :DIR, @directory) { validate }
    assert_includes output, 'Verified 9 sources'
    assert_includes output, 'source workroom: cards=0, comments=0'
    assert_includes output, 'source harley_therapy_engineering: cards=1, comments=1'
    assert_includes output, 'project Workroom: 0'
    assert_includes output, 'No project: 1'
    assert_includes output, 'workflow Engineering: 1'
    assert_includes output, 'status Engineering / Complete: 1'
    assert_includes output, 'archived: 1'
    assert_includes output, 'not archived: 0'
    assert_includes output, 'open: 0, closed: 1'
    assert_includes output,
                    'Verified 2 organisations, 12 projects, 3 workflows; cards=1, comments=1'
    assert_includes output, 'Warning: 1'
    assert_match(/elapsed [\d.]+s/, output)
    assert_equal old, Dataset.find(old.id)
    assert_equal operator, User.find_by!(email_address: 'operator@example.org')
    assert_equal 'GitHub Issues', org.reload.default_workflow.name
    assert_equal(['workroom.json'], @directory.children.map { it.basename.to_s })
    assert_equal 'stale', @directory.join('workroom.json').read
    assert_requested :post, 'https://api.github.com/graphql', times: 7
    assert_requested :get, 'https://api.app.shortcut.com/api/v3/member', times: 1
  end

  test 'loads the links between issues, and names the issues of one it can’t' do
    shortcut
    github(workroom: linked_issues)
    assert_includes validate, 'links joelmoss/workroom: parents=1, children=2, dependencies=1'
    assert_includes validate, 'links joelmoss/codaset: parents=0, children=0, dependencies=0'

    issues = linked_issues
    issues.last[:blockedBy] = page('https://github.com/joelmoss/workroom/issues/9')
    github(workroom: issues)
    output = validate(failure: true)
    assert_includes output, 'links between issues failed'
    assert_includes output, 'joelmoss/workroom#9'
    assert_includes output, 'current dataset retained'
  end

  test 'bad credentials fail without leaking the response or leaving partial files' do
    github
    stub_request(:post, 'https://api.github.com/graphql')
      .with { JSON.parse(it.body).dig('variables', 'name') == 'codaset' }
      .to_return(status: 401, body: 'confidential')

    output = validate(failure: true)
    assert_includes output, 'GitHub codaset'
    assert_includes output, 'credentials'
    assert_requested :post, 'https://api.github.com/graphql',
                     times: 1 do |request|
      JSON.parse(request.body).dig('variables', 'name') == 'codaset'
    end
  end

  test 'backs off for throttling and fails after three attempts' do
    stub_request(:post, 'https://api.github.com/graphql').to_return(status: 429,
                                                                    body: 'confidential')
    output = validate(failure: true)
    assert_includes output, 'retry 1'
    assert_includes output, 'retry 2'
    assert_includes output, 'rate limit'
    assert_requested :post, 'https://api.github.com/graphql', times: 3
  end

  test 'rejects an incomplete source list before fetching' do
    config = @directory.join('sources.yml')
    config.write(Seeds::Exporters.snapshot_sources.except('codaset').to_yaml)
    stub_const(Seeds::Exporters, :CONFIG, config) do
      assert_includes validate(failure: true), 'seven GitHub'
    end
    assert_not_requested :post, 'https://api.github.com/graphql'
  end

  test 'a missing page is fatal even when a stale export claims an empty repository' do
    @directory.join('workroom.json').write('{"tickets":[]}')
    repo = { nameWithOwner: 'joelmoss/workroom',
             issues: { totalCount: 1, nodes: [], pageInfo: { hasNextPage: false } } }
    stub_request(:post, 'https://api.github.com/graphql')
      .to_return(body: { data: { repository: repo } }.to_json)
    assert_includes validate(failure: true), 'pagination'
  end

  test 'duplicate discussion records stop validation' do
    github
    shortcut(duplicate: true)
    assert_includes validate(failure: true), 'duplicate'
  end

  test 'the actual load catches invalid outcome mappings without printing them' do
    github
    shortcut
    old = Dataset.create!(imported_at: 1.day.ago)
    config = @directory.join('sources.yml')
    sources = Seeds::Exporters.snapshot_sources
    sources.dig('harley_therapy_engineering', 'snapshot_statuses', 'Complete')['closes'] =
      'confidential outcome'
    config.write(sources.to_yaml)
    stub_const(Seeds::Exporters, :CONFIG, config) do
      output = validate(failure: true)
      assert_includes output, 'Checking loadability: harley_therapy_engineering failed'
      assert_includes output, 'mappings'
    end
    assert_equal old, Dataset.current
  end

  test 'rejects an unallowlisted operator before any provider requests' do
    ENV['PRIVATE_ACCESS_EMAILS'] = 'other@example.org'
    github
    shortcut
    assert_includes validate(failure: true), 'PRIVATE_ACCESS_EMAILS'
    assert_not_requested :post, 'https://api.github.com/graphql'
  end

  test 'a stored ticket identity that disagrees with the snapshot fails verification' do
    github
    shortcut
    before_insert(Comment, -> { CardSource.sole.update!(external_id: '12') }) do
      assert_includes validate(failure: true), 'Verifying imported records failed'
    end
  end

  private

    def page(*urls)
      { totalCount: urls.size, nodes: urls.map { { url: it } }, pageInfo: { hasNextPage: false } }
    end

    # The first is the parent of the other two, last one first, and the second blocks the third.
    def linked_issues
      urls = (1..3).map { "https://github.com/joelmoss/workroom/issues/#{it}" }
      parent = { url: urls[0] }
      links = [{ subIssues: page(urls[2], urls[1]) }, { parent:, blocking: page(urls[2]) },
               { parent:, blockedBy: page(urls[1]) }]
      urls.zip(links).map.with_index(1) do |(url, own), number|
        { __typename: 'Issue', number:, url:, title: "Issue #{number}", body: '', state: 'OPEN',
          stateReason: nil, createdAt: '2026-01-01T00:00:00Z', updatedAt: '2026-01-01T00:00:00Z',
          closedAt: nil, author: nil, assignedActors: page, labels: page, comments: page,
          parent: nil, milestone: nil, subIssues: page, blocking: page, blockedBy: page, **own }
      end
    end

    def validate(failure: false)
      task = Rake::Task['dogfood:validate']
      task.reenable
      output = capture_io do
        if failure
          error = assert_raises(SystemExit) { task.invoke }
          assert_equal 1, error.status
        else
          task.invoke
        end
      end.join
      if failure
        assert_empty @directory.glob('dogfood-*')
        assert_includes output, 'current dataset retained'
        assert_includes output, 'rerun'
        assert_not_includes output, 'Verified'
      end
      assert_no_match(/synthetic|confidential|operator@example/, output)
      output
    end
end
