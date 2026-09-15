# frozen_string_literal: true

require 'test_helper'

# The point of this file: assert that stream routing is the exact dual of Card.visible_to.
#
# Both encode the same rule in different shapes, and a drift between them is silent in both
# directions — a card leaks to someone who should not see it, or stops being delivered to someone
# who should. So every case asserts the two AGAINST EACH OTHER rather than against a hand-written
# expectation, which is what stops the pair drifting when the visibility rule next changes.
class Sync::StreamsTest < ActiveSupport::TestCase
  def acme = organisations(:acme)
  def globex = organisations(:globex)
  # acme only
  def member = users(:one)
  # acme + globex
  def both = users(:two)
  def stranger = @stranger ||= User.create!(email_address: 'stranger@example.com')

  def build_card(**attrs)
    Card.create!({ title: 'A card', type: :bug, creator: member }.merge(attrs))
  end

  # The assertion every case funnels through.
  def assert_routing_matches_visibility(card, user, message)
    reachable = Sync::Streams.collection_for(card.attributes)
                             .intersect?(Sync::Streams.for_user(user))
    visible = Card.visible_to(user).exists?(id: card.id)

    assert_equal visible, reachable,
                 "#{message}: visible_to says #{visible}, stream routing says #{reachable}"
  end

  test 'org card reaches a member of that org' do
    card = build_card(organisation: acme)
    assert_routing_matches_visibility(card, member, 'acme card / acme member')
  end

  test 'org card does not reach a non-member' do
    card = build_card(organisation: globex, creator: both)
    assert_routing_matches_visibility(card, member, 'globex card / non-member')
  end

  # The case most likely to be got wrong: assignment does NOT grant access to an org card, so the
  # assignee's personal stream must not be in the routing set.
  # Saved without validation on purpose. Card now refuses a non-member assignee, but the routing
  # rule must not *depend* on that validation — rows predating it, or written around it, still have
  # to route correctly. This is the defence-in-depth half.
  test 'org card does not reach an assignee who is not a member' do
    card = build_card(organisation: acme)
    card.assignee = stranger
    card.save!(validate: false)

    assert_not_includes Sync::Streams.collection_for(card.attributes),
                        "cards:user:#{stranger.id}"
    assert_routing_matches_visibility(card, stranger, 'acme card / assigned non-member')
  end

  test 'orphan reaches its creator' do
    card = build_card(organisation: nil)
    assert_routing_matches_visibility(card, member, 'orphan / creator')
  end

  test 'orphan reaches its assignee' do
    card = build_card(organisation: nil, assignee: stranger)
    assert_routing_matches_visibility(card, stranger, 'orphan / assignee')
  end

  test 'orphan does not reach a stranger' do
    card = build_card(organisation: nil)
    assert_routing_matches_visibility(card, stranger, 'orphan / stranger')
  end

  test 'a user in two orgs subscribes to both, plus their own orphan stream' do
    names = Sync::Streams.for_user(both)

    assert_includes names, "cards:org:#{acme.id}"
    assert_includes names, "cards:org:#{globex.id}"
    assert_includes names, "cards:user:#{both.id}"
  end

  # Decision 2A. Reassigning an orphan has to notify the person who is losing it, or the card sits
  # on their board indefinitely and 404s when they click it.
  test 'a write covers the streams of both the old and new assignee' do
    card = build_card(organisation: nil, assignee: member)
    before = card.attributes
    card.assignee = stranger

    names = Sync::Streams.for_write(before:, after: card.attributes)

    assert_includes names, "cards:user:#{member.id}", 'old assignee must be notified'
    assert_includes names, "cards:user:#{stranger.id}", 'new assignee must be notified'
  end

  test 'a write covers the streams of both the old and new organisation' do
    card = build_card(organisation: acme)
    before = card.attributes
    card.organisation = globex

    names = Sync::Streams.for_write(before:, after: card.attributes)

    assert_includes names, "cards:org:#{acme.id}"
    assert_includes names, "cards:org:#{globex.id}"
  end

  test 'a write always includes the card own stream' do
    card = build_card(organisation: acme)

    assert_includes Sync::Streams.for_write(before: card.attributes),
                    "card:#{card.id}"
  end

  test 'accepts symbol and string keys alike' do
    assert_equal Sync::Streams.collection_for('organisation_id' => acme.id),
                 Sync::Streams.collection_for(organisation_id: acme.id)
  end
end
