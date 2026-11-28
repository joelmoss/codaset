# frozen_string_literal: true

require 'test_helper'

# The whole rule matrix lives here, once: every other caller (the commands, the board) is tested
# only for using it. Order matters as much as content — the prototype's `Workflow.check` answers
# with the first rule a move breaks, and so does this.
class Workflow::RulesTest < ActiveSupport::TestCase
  def editorial = workflows(:acme_editorial)

  def project
    @project ||= Project.create!(name: 'Mag', organisation: organisations(:acme),
                                 default_workflow: editorial)
  end

  def card_in(status, **)
    Card.create!(title: 'Story', type: :feature, creator: users(:one), project:,
                 organisation: organisations(:acme), state: statuses(status).id, **)
  end

  def rules(actor = users(:two)) = Workflow::Rules.new(editorial, actor:)

  def check(card, status, actor = users(:two), occupancy: nil)
    rules(actor).check(card, statuses(status), occupancy:)
  end

  test 'an allowed move passes, with no warnings' do
    result = check(card_in(:editorial_drafting), :editorial_editing)

    assert_predicate result, :ok?
    assert_empty result.warnings
  end

  test 'a restricted workflow refuses a move it does not list, naming both statuses' do
    result = check(card_in(:editorial_drafting), :editorial_scheduled)

    assert_equal :not_allowed, result.reason.key
    assert_equal({ from: 'Drafting', to: 'Scheduled' }, result.reason.args)
  end

  test 'a free workflow allows any move the other rules do not refuse' do
    editorial.update!(movement: :free)

    assert_predicate check(card_in(:editorial_drafting), :editorial_published), :ok?
  end

  test 'an archived status, or one of another workflow, is unavailable' do
    card = card_in(:editorial_drafting)
    statuses(:editorial_editing).update!(archived_at: Time.current)

    assert_equal :status_unavailable, check(card, :editorial_editing).reason.key
    assert_equal :status_unavailable, check(card, :acme_plan_todo).reason.key
  end

  test 'a card is never moved to where it already is' do
    assert_equal :already_there, check(card_in(:editorial_drafting), :editorial_drafting).reason.key
  end

  test 'a closed card is refused before any other rule' do
    card = card_in(:editorial_drafting)
    card.update!(closed_at: Time.current, outcome: outcomes(:editorial_spiked))

    # Not allowed by movement either, but closed is the first thing to say.
    assert_equal :closed, check(card, :editorial_scheduled).reason.key
  end

  test 'a status that names roles admits only their holders, in the card organisation' do
    card = card_in(:editorial_legal_review)

    refused = check(card, :editorial_scheduled, users(:two))
    assert_equal :role_required, refused.reason.key
    assert_equal({ roles: 'Legal', status: 'Scheduled' }, refused.reason.args)

    assert_predicate check(card, :editorial_scheduled, users(:one)), :ok?
  end

  test 'movement is checked before roles' do
    assert_equal :not_allowed,
                 check(card_in(:editorial_drafting), :editorial_scheduled, users(:two)).reason.key
  end

  test 'a status that requires an assignee refuses an unassigned card' do
    statuses(:editorial_editing).update!(requires_assignee: true)

    refused = check(card_in(:editorial_drafting), :editorial_editing)
    assert_equal :assignee_required, refused.reason.key

    assigned = card_in(:editorial_drafting, assignee: users(:two))
    assert_predicate check(assigned, :editorial_editing), :ok?
  end

  test 'a card limit warns when a move takes the status past it' do
    statuses(:editorial_editing).update!(card_limit: 2)
    card = card_in(:editorial_drafting)

    assert_empty check(card, :editorial_editing, occupancy: 1).warnings

    result = check(card, :editorial_editing, occupancy: 2)
    assert_predicate result, :ok?
    assert_equal [:over_limit], result.warnings.map(&:key)
  end

  test 'a blocking card limit refuses the move instead' do
    statuses(:editorial_editing).update!(card_limit: 2, card_limit_blocks: true)

    result = check(card_in(:editorial_drafting), :editorial_editing, occupancy: 2)
    assert_equal :limit_reached, result.reason.key
    assert_equal({ status: 'Editing', limit: 2 }, result.reason.args)
  end

  test 'refusals list only the statuses a card may not move to, each with its reason' do
    card = card_in(:editorial_legal_review)

    refusals = rules(users(:two)).refusals(card)

    assert_equal %i[editorial_pitches editorial_commissioned editorial_drafting
                    editorial_scheduled editorial_published].map { statuses(it).id }.sort,
                 refusals.keys.sort
    assert_equal :role_required, refusals[statuses(:editorial_scheduled).id].key
    assert_not refusals.key?(card.current_state), 'its own status is a reorder, never refused'
  end

  test 'refusals cost no query per card' do
    # Loaded the way a board loads them, with the current status folded into the row.
    ids = Array.new(3) { card_in(:editorial_drafting).id }
    cards = Card.where(id: ids).with_current_state.to_a
    rules = rules(users(:two))
    rules.refusals(cards.first)

    assert_no_queries { cards.each { rules.refusals(it) } }
  end

  test 'every reason reads as a sentence from the locale file' do
    result = check(card_in(:editorial_drafting), :editorial_scheduled)

    assert_equal I18n.t('commands.messages.not_allowed', from: 'Drafting', to: 'Scheduled'),
                 result.reason.to_s
  end
end
