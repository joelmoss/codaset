# frozen_string_literal: true

require 'test_helper'

class Seeds::SourceTest < ActiveSupport::TestCase
  def data(tickets: self.tickets)
    {
      'format' => 1, 'organisation' => 'Upstream', 'project' => 'Upstream app',
      'owner' => 'owner.one', 'members' => ['watcher.one'],
      'workflow' => {
        'name' => 'Upstream issues',
        'statuses' => [{ 'name' => 'Triage', 'category' => 'triage' },
                       { 'name' => 'Ready', 'category' => 'not_started' },
                       { 'name' => 'Done', 'category' => 'done', 'closes' => 'Done' }],
        'outcomes' => [{ 'name' => 'Done', 'success' => true },
                       { 'name' => "Won't do", 'success' => false }]
      },
      'tickets' => tickets
    }
  end

  def tickets
    [ticket(1, status: 'Ready'),
     ticket(2, status: 'Done', outcome: 'Done', closed_at: '2026-02-01T10:00:00Z'),
     ticket(3, status: 'Ready', outcome: "Won't do", closed_at: '2026-03-01T10:00:00Z')]
  end

  def ticket(number, status:, outcome: nil, closed_at: nil)
    { 'url' => "https://example.com/issues/#{number}", 'title' => "Ticket #{number}",
      'body' => "Body\n\n    indented", 'type' => 'bug', 'status' => status, 'outcome' => outcome,
      'author' => 'author.one', 'assignee' => nil, 'closed_by' => nil,
      'created_at' => '2026-01-01T10:00:00Z', 'closed_at' => closed_at }
  end

  def card(number)
    Card.find_by!(title: "Ticket #{number}")
  end

  def snapshot(repo = 'one')
    reply = comment('author.one', 'Hello', '2026-01-02T10:00:00Z')
    entry = ticket(1, status: 'Ready').merge(
      'external_id' => 1, 'url' => "https://github.com/org/#{repo}/issues/1",
      'updated_at' => '2026-02-01T10:00:00Z',
      'comments' => [reply.merge('external_id' => 'C1')],
      'children' => [], 'blocking' => [], 'blocked_by' => []
    )
    data(tickets: [entry]).merge('project' => repo,
                                 'source' => { 'provider' => 'github', 'name' => "org/#{repo}" })
  end

  def shortcut_snapshot
    export = snapshot.merge('source' => { 'provider' => 'shortcut', 'name' => 'acme' })
    entry = export['tickets'].sole
    entry['url'] = 'https://app.shortcut.com/acme/story/1/first'
    entry['author'] = { 'id' => 'u1', 'handle' => 'wile' }
    entry['comments'].sole['author'] = entry['author']
    export
  end

  def import(exports, github_login: 'author.one', shortcut_member_id: 'u1',
             allowed: 'operator@example.org')
    operator = User.find_or_create_by!(email_address: 'operator@example.org')
    access = PrivateAccess.new('PRIVATE_ACCESS_EMAILS' => allowed)
    people = Seeds::Source::People.new(operator:, github_login:, shortcut_member_id:, access:)
    sources = exports.map do |data|
      source = data.fetch('source')
      field = source['provider'] == 'github' ? 'repo' : 'workspace'
      { 'provider' => source['provider'], field => source['name'] }
    end
    Seeds::Source.import!(exports.each_with_index.to_h { |data, i| [i, data] },
                          sources: sources.each_with_index.to_h { |config, i| [i, config] },
                          operator:, people:)
  end

  test 'both provider identities map to the allowlisted operator even before access opens' do
    github = snapshot
    github['tickets'].first['author'] = 'Octo'
    import([github, shortcut_snapshot], github_login: 'octo')

    operator = User.find_by!(email_address: 'operator@example.org')
    assert_equal %w[github shortcut], operator.created_cards.map { it.source.provider }.sort
    assert_raises(ArgumentError) { import([github], allowed: 'other@example.org') }
    assert_raises(ArgumentError) { import([github], github_login: '') }
    assert_raises(ArgumentError) { import([github], shortcut_member_id: nil) }
  end

  test 'all owners are assignable, preferring the operator and otherwise a stable choice' do
    first = snapshot
    second = snapshot('two')
    third = snapshot('three')
    fourth = snapshot('four')
    first['tickets'].first['owners'] = %w[zed amy AUTHOR.ONE]
    second['tickets'].first['owners'] = %w[zed amy]
    third['tickets'].first['owners'] = %w[Amy zed]
    fourth['tickets'].first['owners'] = []
    import([first, second, third, fourth])

    org = Organisation.find_by!(name: 'Upstream')
    cards = org.projects.to_h { [it.name, it.cards.sole] }
    assert_equal org.creator, cards['one'].assignee
    assert_equal 'amy@github.invalid', cards['two'].assignee.email_address
    assert_equal cards['two'].assignee, cards['three'].assignee
    assert_nil cards['four'].assignee
    zed = org.members.find_by!(email_address: 'zed@github.invalid')
    assert_predicate Card::Assign.call(card: cards['four'], actor: org.creator, assignee: zed), :ok?
  end

  test 'strict identities require all inputs and reject misplaced links and missing IDs' do
    sources = Seeds::Exporters.snapshot_sources
    assert_not sources.fetch('workroom').key?('members')
    assert_raises(ArgumentError) do
      Seeds::Source.validate_identities!({ 'workroom' => snapshot }, sources:)
    end
    export = snapshot
    export['tickets'].first['url'] = 'https://github.com/org/other/issues/1'
    assert_raises(ArgumentError) { import([export]) }
    export = snapshot
    export['tickets'].first['comments'].first['external_id'] = nil
    assert_raises(ArgumentError) { import([export]) }
  end

  test 'a disabled member keeps attribution even with the same name as the operator' do
    export = shortcut_snapshot
    former = { 'id' => 'u2', 'handle' => 'wile' }
    entry = export['tickets'].sole
    entry['owners'] = [former, entry['author']]
    entry['author'] = former
    reply = entry['comments'].sole
    reply['author'] = former
    entry['comments'] << reply.merge('external_id' => 'C2', 'author' => nil)
    entry['comments'] << reply.merge('external_id' => 'C3', 'author' => { 'id' => 'u3' })
    import([export])

    story = card(1)
    assert_equal story.organisation.creator, story.assignee
    assert_equal 'wile+u2@shortcut.invalid', story.creator.email_address
    assert_equal story.creator, story.comments.find_by!(source_id: 'C1').author
    assert_equal 'unknown@shortcut.invalid',
                 story.comments.find_by!(source_id: 'C2').author.email_address
    assert_equal 'member+u3@shortcut.invalid',
                 story.comments.find_by!(source_id: 'C3').author.email_address
  end

  test 'a snapshot scopes issue numbers and comments by repository, apart from editable text' do
    dataset = import([snapshot, snapshot('two')])

    assert_equal dataset, Dataset.current
    assert_in_delta Time.current, dataset.imported_at, 2
    org = Organisation.find_by!(name: 'Upstream')
    assert_equal ['operator@example.org'], org.members.pluck(:email_address)
    first, second = org.projects.order(:name).map { it.cards.sole }
    assert_equal "Body\n\n    indented", first.description
    assert_equal %w[org/one#1 org/two#1], [first.source.reference, second.source.reference]
    assert_equal dataset, first.source.dataset
    assert_equal ['github', 'org/one', '1', 'https://github.com/org/one/issues/1'],
                 first.source.attributes.values_at('provider', 'scope', 'external_id', 'url')
    assert_equal Time.zone.parse('2026-02-01T10:00:00Z'), first.source.source_updated_at
    assert_equal 'C1', second.comments.sole.source_id
  end

  test 'identical simultaneous comments and local replies share one author-only discussion' do
    export = snapshot
    entry = export['tickets'].sole
    entry['author'] = nil
    entry['owners'] = [nil]
    edited = '2026-01-03T10:00:00Z'
    mine = entry['comments'].sole.merge('author' => 'octo', 'updated_at' => edited,
                                        'edited_at' => edited)
    bot = comment('octo[bot]', 'First', '2026-01-01T12:00:00Z').merge('external_id' => 'C3')
    entry['comments'] = [mine, mine.merge('external_id' => 'C2'), bot]
    import([export], github_login: 'octo')

    issue = card(1)
    assert_nil issue.assignee
    assert_equal 'unknown+author@github.invalid', issue.creator.email_address
    args = { card: issue, actor: issue.organisation.creator }
    assert_predicate Card::AddComment.call(**args, body: 'Local'), :ok?
    discussion = issue.comments.oldest_first.to_a
    assert_equal %w[First Hello Hello Local], discussion.map(&:body)
    assert_equal %w[C1 C2], discussion[1, 2].map(&:source_id).sort
    assert_equal 'octo+bot@github.invalid', discussion.first.author.email_address
    assert_not_predicate discussion.first, :edited?
    assert_equal Time.zone.iso8601(edited), discussion.second.edited_at
    assert_equal Time.zone.iso8601(mine['created_at']), discussion.second.created_at
    assert_equal :not_comment_author,
                 Card::EditComment.call(**args, comment: discussion.first, body: 'No').reason
    assert_equal :not_comment_author,
                 Card::DeleteComment.call(**args, comment: discussion.first).reason
    assert_predicate Card::EditComment.call(**args, comment: discussion.second, body: 'Yes'), :ok?
    assert_equal Time.zone.iso8601(edited), discussion.second.reload.source_edited_at
    assert_equal Time.zone.iso8601(edited), discussion.second.source_updated_at
    assert_predicate Card::DeleteComment.call(**args, comment: discussion.third), :ok?
    assert_equal %w[First Yes Local], issue.comments.oldest_first.pluck(:body)
  end

  test 'a snapshot starts closed without inventing a move, closer or date' do
    export = snapshot
    export['tickets'].first.merge!('status' => 'Done', 'outcome' => 'Done',
                                   'closed_at' => '2026-02-01T10:00:00Z', 'source_closed_at' => nil)
    import([export])

    imported = card(1)
    assert_predicate imported, :closed?
    assert_nil imported.closed_by
    assert_nil imported.known_closed_at
    assert_equal 'Done', imported.source.initial_status
    assert_equal 0, imported.history_seq
    assert_equal Time.zone.parse('2026-02-01T10:00:00Z'), imported.activity_at

    args = { card: imported, actor: imported.creator }
    reopened = Card::Reopen.call(**args)
    assert_predicate Card::Undo.call(**args, **reopened.value.to_h), :ok?
    assert_in_delta Time.current, imported.reload.known_closed_at, 2
    assert_nil imported.source.source_closed_at
  end

  test 'a known source closure survives a local reopening' do
    export = snapshot
    export['tickets'].first.merge!('status' => 'Done', 'outcome' => 'Done',
                                   'closed_at' => '2026-01-30T10:00:00Z',
                                   'closed_by' => 'author.one')
    import([export])
    imported = card(1)
    assert_equal Time.zone.parse('2026-01-30T10:00:00Z'), imported.known_closed_at
    assert_predicate Card::Reopen.call(card: imported, actor: imported.creator), :ok?
    assert_equal imported.creator, imported.reload.source.source_closed_by
    assert_equal Time.zone.parse('2026-01-30T10:00:00Z'), imported.source.source_closed_at
  end

  test 'rejects duplicate stories across workflows and repeated comment IDs across cards' do
    first = shortcut_snapshot
    second = first.deep_dup
    second['workflow']['name'] = 'Another workflow'
    assert_match(/duplicate ticket/, assert_raises(ArgumentError) do
      import([first, second])
    end.message)

    second['tickets'].first.merge!('external_id' => 2, 'url' => 'https://app.shortcut.com/acme/story/2')
    assert_match(/duplicate comment/, assert_raises(ArgumentError) do
      import([first, second])
    end.message)
    assert_nil Dataset.current

    second['source']['name'] = 'other'
    second['tickets'].first.merge!('external_id' => 1, 'url' => 'https://app.shortcut.com/other/story/1')
    import([first, second])
    assert_equal %w[acme other], CardSource.where(external_id: '1').order(:scope).pluck(:scope)
    assert_equal 'sc-1', CardSource.first.reference
  end

  test 'only a new dataset gives the same ticket and its comments fresh local identities' do
    export = snapshot
    first = import([export])
    original = card(1)
    actor = original.creator
    source = original.source
    comment_id = original.comments.sole.id
    workflow = original.workflow
    args = { card: original, actor: }
    assert_not Card::Edit.call(**args, title: 'Changed', description: 'Local').refused?
    assert_not Card::Assign.call(**args, assignee: actor).refused?
    assert_not Card::Move.call(**args, to: workflow.entry_status).refused?
    assert_not Card::Relocate.call(**args, project: nil).refused?
    assert_not Card::Close.call(**args, outcome: workflow.outcomes.first).refused?
    reopened = Card::Reopen.call(**args)
    assert_not reopened.refused?
    assert_not Card::Undo.call(**args, **reopened.value.to_h).refused?
    assert_equal source.attributes, original.reload.source.attributes
    assert_nil Card.create!(title: 'Local', type: :bug, creator: actor).source

    original.destroy!
    assert_not CardSource.exists?(source.id)
    first.destroy!
    travel 1.day do
      second = import([export])
      assert_not_equal first.id, second.id
      assert_operator second.imported_at, :>, first.imported_at
      assert_not_equal original.id, card(1).id
      assert_not_equal comment_id, card(1).comments.sole.id
    end
  end

  test 'a ticket starts in its status, with its own stamps and its source at the end' do
    Seeds::Source.new(data).seed!

    open = card(1)
    assert_equal 'Ready', open.status.name
    assert_not_predicate open, :closed?
    assert_equal Time.zone.parse('2026-01-01T10:00:00Z'), open.created_at
    assert_equal open.created_at, open.activity_at
    assert_equal "Body\n\n    indented\n\nImported from https://example.com/issues/1",
                 open.description
    assert_equal 'author.one@codaset.app', open.creator.email_address
    assert_equal 'Upstream issues', open.project.default_workflow.name
  end

  test 'a ticket closed as done moves to Done when it closed; another closes where it stands' do
    Seeds::Source.new(data).seed!
    closed_at = Time.zone.parse('2026-02-01T10:00:00Z')

    done = card(2)
    assert_equal([%w[Triage 2026-01-01], %w[Done 2026-02-01]],
                 done.transitions.reorder(:sort_key)
                     .map { [Status.find(it.to_state).name, it.created_at.to_date.iso8601] })
    assert_equal ['Done', closed_at, closed_at, closed_at],
                 [done.outcome.name, done.closed_at, done.updated_at, done.activity_at]
    assert_equal [closed_at], done.events.pluck(:created_at)

    wont = card(3)
    assert_equal ['Ready', "Won't do", 'owner.one@codaset.app'],
                 [wont.status.name, wont.outcome.name, wont.closed_by.email_address]
  end

  test 'its organisation has the owner, the named members and the people its tickets name' do
    Seeds::Source.new(data).seed!

    assert_equal %w[author.one owner.one watcher.one],
                 Organisation.find_by!(name: 'Upstream').members.map { it.email_address[/\A[^@]+/] }
                             .sort
  end

  test 'seeding again adds only tickets not already seeded' do
    Seeds::Source.new(data).seed!
    Seeds::Source.new(data(tickets: [*tickets, ticket(4, status: 'Triage')])).seed!

    assert_equal 4, Project.find_by!(name: 'Upstream app').cards.count
  end

  test 'a ticket closed by its status takes its own outcome, on the card and in its history' do
    Seeds::Source.new(data(tickets: [ticket(1, status: 'Done', outcome: "Won't do",
                                               closed_at: '2026-02-01T10:00:00Z')])).seed!

    assert_equal "Won't do", card(1).outcome.name
    assert_equal(["Won't do"], card(1).events.map { it.details['outcome_name'] })
  end

  test 'an open ticket in a status that closes cards is closed by it, as a move there would be' do
    Seeds::Source.new(data(tickets: [ticket(1, status: 'Done')])).seed!

    assert_equal ['Done', Time.zone.parse('2026-01-01T10:00:00Z')],
                 [card(1).outcome&.name, card(1).closed_at]
  end

  test 'a workflow missing a status added to its definition since is reported before any ticket' do
    Seeds::Source.new(data).seed!
    grown = data(tickets: [*tickets, ticket(4, status: 'Blocked')]).deep_dup
    grown['workflow']['statuses'] << { 'name' => 'Blocked', 'category' => 'waiting' }

    error = assert_raises(ArgumentError) { Seeds::Source.new(grown).seed! }
    assert_match(/no Blocked.*replant/, error.message)
    assert_not Card.exists?(title: 'Ticket 4')
  end

  test 'a ticket that fails part way leaves no card, so the next run imports it whole' do
    broken = ticket(1, status: 'Done', outcome: 'Shipped', closed_at: '2026-02-01T10:00:00Z')

    assert_raises(KeyError) { Seeds::Source.new(data(tickets: [broken])).seed! }
    assert_not Card.exists?(title: 'Ticket 1')
  end

  test 'seeding an existing project keeps the workflows its cards are on' do
    Seeds::Source.new(data).seed!
    project = Project.find_by!(name: 'Upstream app')
    old = project.default_workflow
    renamed = data.deep_dup.tap { it['workflow']['name'] = 'Upstream tickets' }

    Seeds::Source.new(renamed).seed!

    assert_equal ['Upstream issues', 'Upstream tickets'], project.reload.workflows.map(&:name).sort
    assert_equal 'Upstream tickets', project.default_workflow.name
    assert_equal old, card(1).workflow
  end

  test "a source named like Codaset's own organisation gets one of its own" do
    Seeds::Source.new(data.merge('organisation' => Organisation.codaset.name)).seed!

    assert_empty Organisation.codaset.projects.where(name: 'Upstream app')
    assert_not_predicate Project.find_by!(name: 'Upstream app').organisation, :codaset?
  end

  def comment(author, body, at) = { 'author' => author, 'body' => body, 'created_at' => at }

  test "a ticket's comments land on its card, by their authors, with their own stamps" do
    commented = ticket(1, status: 'Ready').merge(
      'comments' => [comment('commenter.one', "Seen it\n\n    trace", '2026-01-02T10:00:00.123Z'),
                     comment('author.one', '  ', '2026-01-03T10:00:00Z')]
    )
    Seeds::Source.new(data(tickets: [commented])).seed!

    comment = card(1).comments.sole
    assert_equal ["Seen it\n\n    trace", 'commenter.one@codaset.app'],
                 [comment.body, comment.author.email_address]
    assert_equal Time.zone.parse('2026-01-02T10:00:00.123Z'), comment.created_at
    assert_not_predicate comment, :edited?
    assert_includes Organisation.find_by!(name: 'Upstream').members, comment.author
  end

  test 'seeding again adds the comments made since, on cards already seeded too' do
    first = comment('author.one', 'First', '2026-01-02T10:00:00.5Z')
    Seeds::Source.new(data(tickets: [ticket(1, status: 'Ready').merge('comments' => [first])]))
                 .seed!
    later = ticket(1, status: 'Ready')
            .merge('comments' => [first, comment('author.one', 'Later', '2026-01-04T10:00:00Z')])
    Seeds::Source.new(data(tickets: [later])).seed!

    assert_equal %w[First Later], card(1).comments.oldest_first.pluck(:body)
  end

  test 'two comments by one author in the same second are two, however they arrive' do
    at = '2026-01-02T10:00:00Z'
    first = ticket(1, status: 'Ready').merge('comments' => [comment('author.one', 'One', at)])
    Seeds::Source.new(data(tickets: [first])).seed!
    both = ticket(1, status: 'Ready')
           .merge('comments' => [comment('author.one', 'One', at),
                                 comment('author.one', 'Two', at)])
    Seeds::Source.new(data(tickets: [both])).seed!

    assert_equal %w[One Two], card(1).comments.order(:body).pluck(:body)
  end

  test 'refuses a file in another format' do
    assert_raises(ArgumentError) { Seeds::Source.new(data.merge('format' => 2)) }
  end
end
