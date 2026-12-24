# frozen_string_literal: true

require 'test_helper'

# "Related to" between two cards: one link whichever end it is made from, with no effect on
# anything else.
class Card::RelatedTest < ActiveSupport::TestCase
  setup { @a, @b, @c = %w[A B C].map { card(it) } }

  def card(title, organisation: organisations(:acme), creator: users(:one), **)
    Card.create!(title:, type: :feature, creator:, organisation:, **)
  end

  def act(command, card = @a, actor: users(:one), **)
    command.call(card: Card.find(card.id), actor:, **)
  end

  def relate(card, related) = act(Card::AddRelated, card, related:)
  def unrelate(card, related) = act(Card::RemoveRelated, card, related:)
  def undo(card, result) = act(Card::Undo, card, **result.value.to_h)
  def related(card) = CardRelation.of(card.id).map { it.other(card) }

  test 'links across projects, and is the same link from either end' do
    elsewhere = card('Elsewhere', project: Project.create!(name: 'Website',
                                                           organisation: organisations(:acme)))
    assert_predicate relate(@a, elsewhere), :ok?
    assert_equal [[elsewhere], [@a]], [related(@a), related(elsewhere)]
    assert_equal :already_related, relate(elsewhere, @a).reason
    assert_predicate unrelate(elsewhere, @a), :ok?
    assert_empty related(@a)
    assert_equal :not_related, unrelate(@a, elsewhere).reason
  end

  test 'refuses itself, and a card of another organisation' do
    assert_equal :related_to_itself, relate(@a, @a).reason
    foreign = card('Abroad', organisation: organisations(:globex), creator: users(:two))
    assert_equal :linked_card_missing, relate(@a, foreign).reason
    OrganisationMembership.create!(user: users(:one), organisation: organisations(:globex))
    member = User.find(users(:one).id)
    assert_equal :linked_card_elsewhere,
                 act(Card::AddRelated, @a, actor: member, related: foreign).reason
  end

  test 'stands beside a parent link and a dependency, and leaves both when removed' do
    act(Card::SetParent, @b, parent: @a)
    act(Card::AddBlocker, @b, blocker: @a)
    relate(@a, @b)
    assert_equal 1, @b.reload.open_blocker_count
    unrelate(@a, @b)

    assert_equal [@a.id, 1], [@b.reload.parent_id, @b.blockers.count]
  end

  test 'blocks nothing and holds nothing open' do
    relate(@a, @b)

    assert_predicate act(Card::Move, to: statuses(:acme_plan_doing)), :ok?
    assert_predicate act(Card::Close, outcome: outcomes(:acme_shipped)), :ok?
  end

  test 'both activities say so, and either change is undone once' do
    added = relate(@a, @b)
    removed = unrelate(@b, @a)
    assert_equal :undo_linked_card_changed, undo(@a, added).reason
    assert_predicate undo(@b, removed), :ok?
    assert_equal [@b], related(@a)

    [@a, @b].each do |card|
      entries = card.events.oldest_first.where(action: %w[add_related remove_related])
      assert_equal %w[add_related remove_related add_related], entries.pluck(:action)
      assert_predicate entries.last, :undo?
    end
  end

  test 'deleting a card says so on the ones it was related to' do
    relate(@a, @b)
    relate(@c, @a)
    act(Card::Destroy, title_digest: Card::Destroy.title_digest(@a))

    assert_not CardRelation.exists?
    [@b, @c].each do |card|
      event = card.events.oldest_first.last
      assert_equal %w[remove_related A], [event.action, event.details['other_card_title']]
    end
  end

  test 'a change reaches the pages of both cards' do
    relate(@a, @b)
    link = CardRelation.sole

    assert_equal [@a, @b].map { "card:#{it.id}" }.sort,
                 link.sync_streams(Sync::Snapshot.new(before: link.attributes, after: nil)).sort
    assert_includes Sync::Streams.for_card_page(@a), "card:#{@b.id}"
  end
end
