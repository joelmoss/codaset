# frozen_string_literal: true

require 'test_helper'

# GitHub's links between issues, loaded as links between cards and compared one by one.
class SeedsSourceLinksTest < ActiveSupport::TestCase
  Links = Seeds::Source::Links

  setup { @dataset = Dataset.create!(imported_at: Time.current) }

  def url(number, repo: 'workroom') = "https://github.com/joelmoss/#{repo}/issues/#{number}"

  # Issues by number, each with the numbers of its `children` and of what it is `blocked_by`. The
  # other side of every link is filled in, as GitHub gives both.
  def exports(issues, provider: 'github')
    tickets = issues.map do |number, links|
      parent = issues.find { |_, other| other[:children]&.include?(number) }&.first
      blocking = issues.select { |_, other| other[:blocked_by]&.include?(number) }.keys
      { 'url' => url(number), 'external_id' => number, 'parent' => parent && url(parent),
        'children' => Array(links[:children]).map { url(it) },
        'blocked_by' => Array(links[:blocked_by]).map { url(it) },
        'blocking' => blocking.map { url(it) } }
    end
    { 'workroom' => { 'source' => { 'provider' => provider, 'name' => 'joelmoss/workroom' },
                      'tickets' => tickets } }
  end

  def load(exports)
    exports.values.flat_map { it['tickets'] }.each do |ticket|
      card = Card.create!(title: ticket['url'], type: :chore, creator: users(:one),
                          organisation: organisations(:acme))
      card.create_source!(dataset: @dataset, provider: 'github', scope: 'joelmoss/workroom',
                          external_id: ticket['external_id'], url: ticket['url'])
    end
    Links.new(exports).tap { it.load!(@dataset) }
  end

  def card(number) = CardSource.find_by!(url: url(number)).card
  def numbers(cards) = cards.map { it.source.external_id.to_i }

  def assert_invalid(message, &)
    assert_match message, assert_raises(Links::Invalid, &).message
  end

  test 'keeps GitHub’s order of children, not the issues’, and which issue blocks which' do
    links = load(exports({ 1 => { children: [4, 2, 3] }, 2 => {}, 3 => { blocked_by: [4, 5] },
                           4 => {}, 5 => {} }))

    assert_nil links.verify!
    assert_equal [4, 2, 3], numbers(card(1).children.in_child_order)
    assert_equal [4, 5], numbers(card(3).blockers).sort
    assert_empty card(3).blocked_cards
    assert_equal({ 'joelmoss/workroom' => [1, 3, 2] }, links.counts)
    assert_empty CardEvent.where(card: [card(1), card(3)])
    assert_equal [0, 0], [card(2), card(3)].map(&:history_seq)
  end

  test 'the check fails for children in another order, though they are the same ones' do
    links = load(exports({ 1 => { children: [4, 2] }, 2 => {}, 4 => {} }))
    card(4).update!(child_position: 9)
    assert_invalid(%r{order differ: joelmoss/workroom#1\z}) { links.verify! }
  end

  test 'the check fails for a dependency the wrong way round, a missing one and an extra one' do
    links = load(exports({ 1 => { blocked_by: [2] }, 2 => {}, 3 => {} }))
    CardDependency.sole.update!(blocker: card(1), blocked: card(2))
    assert_invalid(%r{Dependencies differ: joelmoss/workroom#1, joelmoss/workroom#2}) do
      links.verify!
    end
    CardDependency.sole.destroy!
    assert_invalid(/Dependencies differ/) { links.verify! }

    CardDependency.create!(blocker: card(2), blocked: card(1))
    assert_nil links.verify!
    CardDependency.create!(blocker: card(3), blocked: card(1))
    assert_invalid(/#3/) { links.verify! }
  end

  test 'the check fails for a link of a card that no issue made' do
    links = load(exports({ 1 => {} }))
    loose = Card.create!(title: 'Loose', type: :chore, creator: users(:one),
                         organisation: organisations(:acme))
    CardDependency.create!(blocker: loose, blocked: card(1))
    assert_invalid(/no issue has/) { links.verify! }
  end

  test 'refuses links Codaset can’t hold, naming the issues, before writing any' do
    { %r{children of its own: joelmoss/workroom#2\z} => { 1 => { children: [2] },
                                                          2 => { children: [3] }, 3 => {} },
      %r{loop: joelmoss/workroom#1, joelmoss/workroom#2} => { 1 => { blocked_by: [2] },
                                                              2 => { blocked_by: [1] } },
      %r{not in the import: joelmoss/workroom#9\z} => { 1 => { blocked_by: [9] } } }
      .each do |message, issues|
      assert_invalid(message) { Links.new(exports(issues)).load!(@dataset) }
    end
    assert_equal 0, CardDependency.count + Card.where.not(parent_id: nil).count
  end

  test 'says a linked issue is not in the import whichever end names it' do
    { 'parent' => url(9), 'children' => [url(9)], 'blocking' => [url(9)],
      'blocked_by' => [url(9)] }.each do |field, outside|
      lone = exports({ 1 => {} })
      lone['workroom']['tickets'].sole[field] = outside
      assert_invalid(/not in the import: joelmoss.workroom#9\z/) { Links.new(lone).load!(@dataset) }
    end
  end

  test 'names the issues in a loop, not the many behind it' do
    behind = (1..15).index_with { { blocked_by: [98] } }
    looped = exports({ **behind, 98 => { blocked_by: [99] }, 99 => { blocked_by: [98] } })
    assert_invalid(/loop: joelmoss.workroom#98, joelmoss.workroom#99\z/) do
      Links.new(looped).load!(@dataset)
    end
  end

  test 'refuses an issue read before a change beside one read after it' do
    parent = exports({ 1 => { children: [2] }, 2 => {} })
    parent['workroom']['tickets'].last['parent'] = nil
    assert_invalid(/parent disagree/) { Links.new(parent).load!(@dataset) }
    blocked = exports({ 1 => { blocked_by: [2] }, 2 => {} })
    blocked['workroom']['tickets'].last['blocking'] = []
    assert_invalid(/blocker disagree/) { Links.new(blocked).load!(@dataset) }
  end

  test 'leaves out a snapshot’s links from anywhere else' do
    assert_empty Links.new(exports({ 1 => { children: [2] } }, provider: 'shortcut')).children
  end
end
