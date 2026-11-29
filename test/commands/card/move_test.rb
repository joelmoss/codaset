# frozen_string_literal: true

require 'test_helper'

# The rules themselves are Workflow::RulesTest's. This covers what the command adds: it asks them,
# writes status and order together, counts the destination for card limits, and records who.
class Card::MoveTest < ActiveSupport::TestCase
  setup do
    @project = Project.create!(name: 'Board', organisation: organisations(:acme))
  end

  def todo = statuses(:acme_plan_todo)
  def doing = statuses(:acme_plan_doing)
  def done = statuses(:acme_plan_done)

  def card(title = 'Card', status = todo, project: @project, **)
    Card.create!(title:, type: :feature, creator: users(:one), project:,
                 organisation: organisations(:acme), state: status.id, **)
  end

  def move(card, to, actor: users(:one), **) = Card::Move.call(card:, to:, actor:, **)

  def order(*cards) = Card.where(id: cards).in_board_order.pluck(:id)

  # The workflow, shared, so an edit to its rules takes turns with the move; both columns a move
  # touches, in id order, so two moves that cross, each into the other's column, take turns rather
  # than deadlock while renumbering; then the card (ADR 0005).
  test 'a move locks its workflow shared, its two statuses in id order, then the card' do
    moving = card

    locks = locks_taken { move(moving, doing) }

    expected = [['workflows', todo.workflow_id, 'FOR SHARE'],
                *[todo.id, doing.id].sort.map { ['statuses', it, 'FOR NO KEY UPDATE'] },
                ['cards', moving.id, 'FOR UPDATE']]
    assert_equal expected, locks.first(4)
  end

  # The source is read before the card is locked; locking the status it has moved to after the
  # card would invert the order, so somebody getting there first is a refusal.
  test 'a card moved by somebody else before the lock is refused, not moved' do
    moving = card
    done_id = done.id

    result = interleaving(Status, -> { Card.find(moving.id).transition_to!(done_id) }) do
      move(moving, doing)
    end

    assert_equal :card_moved, result.reason
    # The simulated move shares this test's transaction, so the refusal rolls it back too.
    assert_not_equal doing, moving.reload.status
  end

  # The rules are read under the locks, the workflow's among them, so an edit to them committing
  # before the move is let in is the rule the move answers to.
  test 'a rule changed the moment the locks were granted is the rule the move answers to' do
    moving = card
    workflow = doing.workflow
    require_assignee = lambda do
      Workflows::SetStatusRequiresAssignee.call(workflow:, actor: workflow.organisation.creator,
                                                status_id: doing.id, required: true)
    end

    result = interleaving(Status, require_assignee) { move(moving, doing) }

    assert_equal :assignee_required, result.reason
  end

  test 'moves a card, records who moved it, and places it before its anchor' do
    first = card('First', doing, board_position: 1)
    last = card('Last', doing, board_position: 2)
    moving = card

    result = move(moving, doing, actor: users(:two), before: last.id)

    assert_predicate result, :ok?
    assert_equal doing, moving.reload.status
    assert_equal users(:two).id, moving.current_transition.metadata['actor_id']
    assert_equal [first.id, moving.id, last.id], order(first, last, moving)
  end

  test 'a drop with no anchor lands at the end; an after-anchor lands after it' do
    anchor = card('Anchor', doing, board_position: 1)
    successor = card('Successor', doing, board_position: 2)
    moving = card

    assert_predicate move(moving, doing, after: anchor.id), :ok?
    assert_equal [anchor.id, moving.id, successor.id], order(anchor, successor, moving)

    assert_predicate move(moving, doing), :ok?
    assert_equal [anchor.id, successor.id, moving.id], order(anchor, successor, moving)
  end

  test 'a drop into its own status reorders it without a transition or a rules check' do
    first = card('First', doing, board_position: 1)
    moving = card('Moving', doing, board_position: 2)
    transitions = moving.transitions.count

    assert_predicate move(moving, doing, before: first.id), :ok?
    assert_equal [moving.id, first.id], order(first, moving)
    assert_equal transitions, moving.transitions.count
  end

  test 'a refused move writes nothing and says why' do
    moving = card
    moving.update!(closed_at: Time.current, outcome: outcomes(:acme_shipped))

    result = move(moving, doing)

    assert_equal :closed, result.reason
    assert_equal todo, moving.reload.status
  end

  test 'a stale anchor is refused, and so is giving both anchors' do
    anchor = card('Anchor', done)
    moving = card

    assert_equal :anchor_moved, move(moving, doing, after: anchor.id).reason
    assert_equal :anchor_moved, move(moving, doing, before: anchor.id, after: anchor.id).reason
    assert_equal todo, moving.reload.status
  end

  test 'a card limit counts the open cards of the card project in the destination' do
    doing.update!(card_limit: 1, card_limit_blocks: true)
    card('Elsewhere', doing, project: nil)
    card('Closed', doing).update!(closed_at: Time.current, outcome: outcomes(:acme_shipped))

    assert_predicate move(card('First'), doing), :ok?
    assert_equal :limit_reached, move(card('Second'), doing).reason
  end

  test 'a warning limit lets the move through and says so' do
    doing.update!(card_limit: 1)
    card('Already there', doing)

    result = move(card, doing)

    assert_predicate result, :ok?
    assert_equal [:over_limit], result.warnings.map(&:first)
  end

  # Each status has one card order, shared by every board that shows it (ADR 0004): the
  # organisation-wide board drops a card between cards of other projects, and each project's
  # board shows its own cards in that same order.
  test 'a status has one order across every project using its workflow' do
    elsewhere = Project.create!(name: 'Elsewhere', organisation: organisations(:acme))
    ours = card('Ours', doing, board_position: 1)
    theirs = card('Theirs', doing, project: elsewhere, board_position: 2)
    moving = card('Moving', doing, board_position: 3)

    assert_predicate move(moving, doing, before: theirs.id), :ok?
    assert_equal [ours.id, moving.id, theirs.id], order(ours, theirs, moving)

    assert_predicate move(moving, doing, before: ours.id), :ok?
    assert_equal [moving.id, ours.id, theirs.id], order(ours, theirs, moving)
  end

  test 'the rules are asked as the actor' do
    project = Project.create!(name: 'Mag', organisation: organisations(:acme),
                              default_workflow: workflows(:acme_editorial))
    story = card('Story', statuses(:editorial_legal_review), project:)

    assert_equal :role_required, move(story, statuses(:editorial_scheduled), actor: users(:two))
      .reason
    assert_predicate move(story, statuses(:editorial_scheduled), actor: users(:one)), :ok?
  end

  # Close-on-arrival is Card#transition_to!'s; this proves the command moves through it.
  test 'a move into a status that closes its cards closes the card, as the actor' do
    done.update!(closes_with_outcome: outcomes(:acme_shipped))
    moving = card('Finishing', doing)

    assert_predicate move(moving, done, actor: users(:two)), :ok?
    moving.reload
    assert_equal outcomes(:acme_shipped), moving.outcome
    assert_equal users(:two), moving.closed_by
  end

  # Somebody archives the destination, or moves the card's project, between the command reading
  # the status and Stateful's graph check under the card lock. Nothing is broken, so it is a
  # refusal rather than an exception — and the board answers 422, not 500.
  test 'a destination that stops being reachable mid-move is refused, not raised' do
    raiser = Module.new do
      def transition_to!(...) = raise(ModelConcerns::Stateful::InvalidTransition, 'too late')
    end
    Card.prepend(raiser)
    moving = card

    begin
      result = move(moving, doing)
    ensure
      raiser.module_eval { remove_method :transition_to! }
    end

    assert_equal :status_missing, result.reason
    assert_equal todo, moving.reload.status
  end

  test 'a card the actor cannot see is refused' do
    stranger = User.create!(email_address: 'stranger@example.com')

    assert_equal :not_visible, move(card, doing, actor: stranger).reason
  end

  test 'a committed move signals the board and the card' do
    moving = card
    Sync::Buffer.discard!
    Sync::Store.current.clear!
    names = [Sync::Streams.for_organisation_board(moving.organisation_id),
             Sync::Streams.for_record(moving.id)]

    move(moving, doing)

    assert(Sync::Stream.head(names).values.all?(&:present?), 'a stream was not bumped')
  end
end
