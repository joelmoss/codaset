# frozen_string_literal: true

require 'test_helper'

# Moving a card to another workflow of its project, or to another project (ADR 0004): it keeps its
# status when the destination uses its workflow, else the person picks a workflow and status.
class Card::RelocateTest < ActiveSupport::TestCase
  setup do
    @triage = bug_triage
    @delivery = delivery
    @platform = two_workflow_project(triage: @triage, delivery_workflow: @delivery)
  end

  def card(status = status_named(@triage, 'Fixing'), project: @platform)
    Card.create!(title: 'Card', type: :bug, creator: users(:one), project:,
                 organisation: organisations(:acme), state: status.id,
                 starting_workflow_id: status.workflow_id)
  end

  def relocate(card, **) = Card::Relocate.call(card:, actor: users(:one), **)

  test 'a relocation cannot leave an unlocked project even when the status stayed the same' do
    stale = card
    assert_predicate relocate(Card.find(stale.id), project: nil), :ok?

    assert_equal :card_moved, relocate(stale, project: @platform).reason
    assert_nil stale.reload.project
  end

  test 'an unchanged position cannot issue a relocation token for the preceding action' do
    moving = card
    result = relocate(moving, project: @platform, status: moving.status)

    assert_equal :action_unavailable, result.reason
    assert_nil result.value
  end

  test 'a new card starts on the workflow its creator picked, in its entry status' do
    card = Card.create!(title: 'Ship it', type: :feature, creator: users(:one),
                        project: @platform, organisation: organisations(:acme),
                        starting_workflow_id: @delivery.id)

    assert_equal @delivery, card.workflow
    assert_equal 'Backlog', card.status.name
  end

  test 'a new card cannot start on a workflow its project does not use' do
    card = Card.new(title: 'Ship it', type: :feature, creator: users(:one), project: @platform,
                    organisation: organisations(:acme),
                    starting_workflow_id: workflows(:acme_editorial).id)

    assert_not_predicate card, :valid?
    assert card.errors.added?(:starting_workflow_id, :not_used)
  end

  test 'moves a card to another workflow of its project, into the status picked' do
    card = card()

    result = relocate(card, project: @platform, status: status_named(@delivery, 'Shipped'))

    assert_predicate result, :ok?
    assert_equal 'Shipped', card.reload.status.name
    assert_equal users(:one).id, card.current_transition.metadata['actor_id']
  end

  test 'moving to a project that uses its workflow keeps its status' do
    other = Project.create!(name: 'Other', organisation: organisations(:acme),
                            default_workflow: @triage)
    card = card()

    assert_predicate relocate(card, project: other), :ok?
    assert_equal other, card.reload.project
    assert_equal 'Fixing', card.status.name
  end

  test 'moving to a project that does not use its workflow needs a status there' do
    card = card()

    result = relocate(card, project: Project.create!(name: 'Elsewhere',
                                                     organisation: organisations(:acme)))

    assert_equal :workflow_needed, result.reason
    assert_equal @platform, card.reload.project
  end

  test 'refuses a status on a workflow the destination project does not use' do
    card = card()
    elsewhere = Project.create!(name: 'Elsewhere', organisation: organisations(:acme))

    result = relocate(card, project: elsewhere, status: status_named(@delivery, 'Backlog'))

    assert_equal :workflow_not_used, result.reason
  end

  test 'moves a card to another project and a status on one of its workflows' do
    card = card()
    elsewhere = Project.create!(name: 'Elsewhere', organisation: organisations(:acme))

    result = relocate(card, project: elsewhere, status: statuses(:acme_build_doing))

    assert_predicate result, :ok?
    assert_equal elsewhere, card.reload.project
    assert_equal statuses(:acme_build_doing), card.status
  end

  test 'a card with no project may go to any of its organisation workflows' do
    card = card(project: nil)

    assert_predicate relocate(card, project: nil, status: statuses(:editorial_pitches)), :ok?
    assert_equal statuses(:editorial_pitches), card.reload.status
  end

  test 'a project in another organisation is refused' do
    globex = Project.create!(name: 'Globex', organisation: organisations(:globex))

    assert_equal :project_missing,
                 relocate(card, project: globex, status: statuses(:globex_backlog)).reason
  end

  test 'entering a status still passes its entry rules' do
    status_named(@delivery, 'Shipped').update!(requires_assignee: true)

    result = relocate(card, project: @platform, status: status_named(@delivery, 'Shipped'))

    assert_equal :assignee_required, result.reason
  end

  test 'arriving in another workflow status that closes its cards closes the card, as the actor' do
    shipped = status_named(@delivery, 'Shipped')
    outcome = @delivery.outcomes.active.first
    shipped.update!(closes_with_outcome: outcome)
    card = card()

    assert_predicate Card::Relocate.call(card:, actor: users(:two), project: @platform,
                                         status: shipped), :ok?
    card.reload
    assert_equal outcome, card.outcome
    assert_equal users(:two), card.closed_by
  end

  test 'arriving in another project and a status that closes its cards closes it there' do
    doing = statuses(:acme_build_doing)
    doing.update!(closes_with_outcome: doing.workflow.outcomes.active.first)
    elsewhere = Project.create!(name: 'Elsewhere', organisation: organisations(:acme))
    card = card()

    assert_predicate relocate(card, project: elsewhere, status: doing), :ok?
    card.reload
    assert_predicate card, :closed?
    assert_equal elsewhere, card.project
    assert_equal doing, card.status
  end

  test 'changing project and keeping the status still answers to its blocking card limit' do
    other = Project.create!(name: 'Other', organisation: organisations(:acme),
                            default_workflow: @triage)
    fixing = status_named(@triage, 'Fixing')
    fixing.update!(card_limit: 1, card_limit_blocks: true)
    card(project: other)
    moving = card

    assert_equal :limit_reached, relocate(moving, project: other).reason
    assert_equal @platform, moving.reload.project
  end

  test 'changing project and keeping the status warns over a card limit there' do
    other = Project.create!(name: 'Other', organisation: organisations(:acme),
                            default_workflow: @triage)
    status_named(@triage, 'Fixing').update!(card_limit: 1)
    card(project: other)

    result = relocate(card, project: other)

    assert_predicate result, :ok?
    assert_equal [:over_limit], result.warnings.map(&:first)
  end

  # The status it leaves and the one it lands in are locked before the card, as Card::Move locks
  # them, so relocations and moves take turns and a blocking card limit holds against all of them.
  test 'a relocation into a status locks both statuses before the card' do
    card = card()
    elsewhere = Project.create!(name: 'Elsewhere', organisation: organisations(:acme))

    locks = locks_taken { relocate(card, project: elsewhere, status: statuses(:acme_build_doing)) }

    assert_equal [@platform.id, elsewhere.id].sort, locks[2, 2].map(&:second)
    assert_equal([['workflows', 'FOR SHARE'], ['workflows', 'FOR SHARE'],
                  ['projects', 'FOR NO KEY UPDATE'], ['projects', 'FOR NO KEY UPDATE'],
                  ['statuses', 'FOR NO KEY UPDATE'],
                  ['statuses', 'FOR NO KEY UPDATE'], ['cards', 'FOR UPDATE']],
                 locks.first(7).map { [it.first, it.last] })
  end

  test 'a relocation that keeps the status locks that status before the card' do
    other = Project.create!(name: 'Other', organisation: organisations(:acme),
                            default_workflow: @triage)
    card = card()

    locks = locks_taken { relocate(card, project: other) }

    assert_equal([['workflows', 'FOR SHARE'], ['projects', 'FOR NO KEY UPDATE'],
                  ['projects', 'FOR NO KEY UPDATE'],
                  ['statuses', 'FOR NO KEY UPDATE'], ['cards', 'FOR UPDATE']],
                 locks.first(5).map { [it.first, it.last] })
  end

  # The status a card keeps is read before the card is locked. Locking the one it has moved to
  # after the card would deadlock against Card::Move, so somebody getting there first is a refusal.
  test 'a card moved by somebody else before the lock is refused, not relocated' do
    other = Project.create!(name: 'Other', organisation: organisations(:acme),
                            default_workflow: @triage)
    card = card()
    fixed_id = status_named(@triage, 'Fixed').id
    # Somebody else's move lands while this relocation waits for the status lock.
    result = interleaving(Status, -> { Card.find(card.id).transition_to!(fixed_id) }) do
      relocate(card, project: other)
    end

    assert_equal :card_moved, result.reason
    assert_equal @platform, card.reload.project
  end

  # Callers with ids rather than records — a form, later the API — get the same refusals: a
  # project or status named but not there is never read as "no project" or "keep its status".
  test 'a project id that is not there is refused, never read as no project' do
    card = card()

    assert_equal :project_missing, relocate(card, project: SecureRandom.uuid).reason
    assert_equal @platform, card.reload.project
  end

  test 'a status id that is not there is refused, never read as keep its status' do
    assert_equal :status_missing,
                 relocate(card, project: @platform.id, status: SecureRandom.uuid).reason
  end

  test 'takes the project and status by id' do
    card = card()

    result = relocate(card, project: @platform.id, status: status_named(@delivery, 'Shipped').id)

    assert_predicate result, :ok?
    assert_equal 'Shipped', card.reload.status.name
  end

  test 'a blank project id means no project' do
    card = card(project: nil)

    assert_predicate relocate(card, project: '', status: statuses(:editorial_pitches).id), :ok?
    assert_nil card.reload.project
  end
end
