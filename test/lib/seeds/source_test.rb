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

  test 'a ticket starts in its status, with its own stamps and its source at the end' do
    Seeds::Source.new(data).seed!

    open = card(1)
    assert_equal 'Ready', open.status.name
    assert_not_predicate open, :closed?
    assert_equal Time.zone.parse('2026-01-01T10:00:00Z'), open.created_at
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
    assert_equal ['Done', closed_at, closed_at],
                 [done.outcome.name, done.closed_at, done.updated_at]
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
