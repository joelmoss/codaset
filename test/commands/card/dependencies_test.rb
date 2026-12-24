# frozen_string_literal: true

require 'test_helper'

# One card blocking another: Card::AddBlocker, Card::RemoveBlocker, their Undo, and what is left
# when a card in one is deleted.
class Card::DependenciesTest < ActiveSupport::TestCase
  setup { @a, @b, @c, @d = %w[A B C D].map { card(it) } }

  def card(title, organisation: organisations(:acme), creator: users(:one), **)
    Card.create!(title:, type: :feature, creator:, organisation:, **)
  end

  def fresh(card) = Card.find(card.id)

  def block(blocked, by:, actor: users(:one))
    Card::AddBlocker.call(card: fresh(blocked), actor:, blocker: fresh(by))
  end

  def unblock(blocked, by:)
    Card::RemoveBlocker.call(card: fresh(blocked), actor: users(:one), blocker: fresh(by))
  end

  def undo(card, result)
    Card::Undo.call(card: fresh(card), actor: users(:one), **result.value.to_h)
  end

  def close(card)
    Card::Close.call(card: fresh(card), actor: users(:one), outcome: outcomes(:acme_wont_do))
  end

  test 'a card has several blockers and blocks several, across projects' do
    project = Project.create!(name: 'Website', organisation: organisations(:acme))
    elsewhere = card('Elsewhere', project:)

    [block(@a, by: @b), block(@a, by: elsewhere), block(@c, by: @b)].each do |result|
      assert_predicate result, :ok?
    end
    assert_equal [@b, elsewhere].to_set, @a.blockers.to_set
    assert_equal [@a, @c].to_set, @b.blocked_cards.to_set
  end

  test 'a parent and its child may block each other either way, only when asked' do
    Card::SetParent.call(card: fresh(@b), actor: users(:one), parent: fresh(@a))
    assert_not CardDependency.exists?

    assert_predicate block(@a, by: @b), :ok?
    unblock(@a, by: @b)
    assert_predicate block(@b, by: @a), :ok?
  end

  test 'refuses itself, a duplicate, and a card of another organisation' do
    assert_equal :blocks_itself, block(@a, by: @a).reason
    block(@a, by: @b)
    assert_equal :already_blocks, block(@a, by: @b).reason

    foreign = card('Abroad', organisation: organisations(:globex), creator: users(:two))
    assert_equal :linked_card_missing, block(@a, by: foreign).reason
    OrganisationMembership.create!(user: users(:one), organisation: organisations(:globex))
    assert_equal :linked_card_elsewhere,
                 block(@a, by: foreign, actor: User.find(users(:one).id)).reason
  end

  test 'an edited undo names nothing of a card in another organisation' do
    foreign = card('Secret', organisation: organisations(:globex), creator: users(:two))
    token = Card::UndoToken.new(action: 'add_blocker', link: 0, other_id: foreign.id)

    assert_equal :linked_card_missing,
                 Card::Undo.call(card: fresh(@a), actor: users(:one), **token.to_h).reason
  end

  test 'refuses a loop of any length, through closed cards too, and names the way round' do
    block(@b, by: @a)
    direct = block(@a, by: @b)
    assert_equal [:dependency_loop, 'B → A → B'], [direct.reason, direct.interpolations[:cards]]

    block(@c, by: @b)
    block(@d, by: @c)
    # A second way round, to be sure one card reached twice is walked once.
    block(@d, by: @b)
    close(@b)
    result = block(@a, by: @d)
    assert_equal :dependency_loop, result.reason
    assert_equal 'D → A → B → D', result.interpolations[:cards]
    assert_predicate block(@d, by: @a), :ok?
  end

  test 'a long loop is named by its ends, so that the message stays short' do
    chain = Array.new(12) { card("Step #{it} #{'x' * 80}") }
    chain.each_cons(2) { |blocker, blocked| block(blocked, by: blocker) }

    message = block(chain.first, by: chain.last).message
    assert_includes message, '…'
    assert_operator message.length, :<, 400
  end

  test 'is blocked while a blocker is open, wherever it is, and neither move the blocked card' do
    done = statuses(:acme_plan_done)
    Card::Move.call(card: fresh(@b), actor: users(:one), to: done)
    block(@a, by: @b)
    before = fresh(@a).current_state

    assert_equal [@b], @a.blockers.unclosed.to_a
    close(@b)
    assert_empty @a.blockers.unclosed
    Card::Reopen.call(card: fresh(@b), actor: users(:one))
    assert_equal [@b], @a.blockers.unclosed.to_a
    assert_equal before, fresh(@a).current_state
  end

  test 'both activities record it, and the history number does not move' do
    assert_no_difference(-> { fresh(@a).history_seq }) do
      block(@a, by: @b)
      unblock(@a, by: @b)
    end

    assert_equal([%w[add_blocker B], %w[remove_blocker B]], entries(@a))
    assert_equal([%w[add_blocked A], %w[remove_blocked A]], entries(@b))
    assert_equal :not_blocked_by, unblock(@a, by: @b).reason
  end

  def entries(card)
    card.events.oldest_first.map { [it.action, it.details['other_card_title']] }
  end

  test 'undoes either way, marked as an undo, and only once' do
    added = block(@a, by: @b)
    assert_predicate undo(@a, added), :ok?
    assert_not CardDependency.exists?
    assert_predicate @a.events.oldest_first.last, :undo?
    assert_equal :undo_linked_card_changed, undo(@a, added).reason

    block(@a, by: @b)
    removed = unblock(@a, by: @b)
    assert_predicate undo(@a, removed), :ok?
    assert_equal [@b], @a.blockers.to_a
  end

  test 'an undo survives changes to other links, and answers to the rules' do
    removed = [block(@a, by: @b), unblock(@a, by: @b)].last
    block(@a, by: @c)
    Card::Edit.call(card: fresh(@a), actor: users(:one), title: 'Renamed')
    block(@b, by: @a)
    assert_equal :dependency_loop, undo(@a, removed).reason

    unblock(@b, by: @a)
    assert_predicate undo(@a, removed), :ok?
  end

  test 'deleting a card takes only its own links, and says so on the others' do
    block(@b, by: @a)
    removed = [block(@c, by: @b), unblock(@c, by: @b)].last
    block(@c, by: @b)
    block(@d, by: @c)
    Card::Destroy.call(card: fresh(@b), actor: users(:one),
                       title_digest: Card::Destroy.title_digest(@b),
                       unblocked_digest: Card::Destroy.unblocked_digest(@b))

    assert_equal [[@c.id, @d.id]], CardDependency.pluck(:blocker_id, :blocked_id)
    assert_equal %w[remove_blocked B], entries(@a).last
    assert_equal %w[remove_blocker B], entries(@c).last
    assert_equal :undo_linked_card_gone, undo(@c, removed).reason
  end

  test 'a change to a blocker, or to the link, reaches the pages of both cards' do
    link = CardDependency.create!(blocker: @b, blocked: @a)

    streams = link.sync_streams(Sync::Snapshot.new(before: link.attributes, after: nil))
    assert_equal ["card:#{@b.id}", "card:#{@a.id}", "cards:org:#{@a.organisation_id}"], streams
    assert_includes Sync::Streams.for_card_page(@a), "card:#{@b.id}"
    assert_includes Sync::Streams.for_card_page(@b), "card:#{@a.id}"

    # Whether deleting one blocker frees the card depends on the other.
    CardDependency.create!(blocker: @c, blocked: @a)
    assert_includes Sync::Streams.for_card_page(@b), "card:#{@c.id}"
  end
end
