# frozen_string_literal: true

require 'test_helper'

# What the card panel offers a viewer, and why anything it offers is refused. The rules themselves
# are Workflow::RulesTest's; this covers which statuses each action picks and that it carries the
# rules' answer for the viewer.
class Card::ActionsTest < ActiveSupport::TestCase
  setup do
    @project = Project.create!(name: 'Board', organisation: organisations(:acme))
  end

  def card(status, workflow_project: @project, **)
    Card.create!(title: 'Card', type: :feature, creator: users(:one), project: workflow_project,
                 organisation: organisations(:acme), state: status.id, **)
  end

  def actions(card, actor: users(:one)) = Card::Actions.new(card, actor:)

  def editorial_project
    Project.create!(name: 'Magazine', organisation: organisations(:acme),
                    default_workflow: workflows(:acme_editorial))
  end

  # --- Advance ----------------------------------------------------------------------------------

  test 'advance walks board order, skipping Triage and Waiting statuses' do
    advance = actions(card(statuses(:acme_triage))).primary

    assert_equal :advance, advance.verb
    assert_equal statuses(:acme_plan_todo), advance.status
    assert_predicate advance, :allowed?

    assert_nil actions(card(statuses(:acme_build_done))).primary
  end

  test 'advance skips a status the card may not move to' do
    statuses(:acme_plan_todo).update!(requires_assignee: true)

    advance = actions(card(statuses(:acme_triage))).primary
    assert_equal statuses(:acme_plan_doing), advance.status
  end

  test 'advance skips Waiting, Triage and archived statuses even between ordinary steps' do
    story = card(statuses(:acme_plan_todo))
    statuses(:acme_plan_doing).update!(archived_at: Time.current)
    statuses(:acme_triage).update!(position: 3)
    statuses(:acme_on_hold).update!(position: 3)

    panel = actions(story.reload)
    assert_equal statuses(:acme_plan_done), panel.primary.status
    assert_not_includes panel.moves.map(&:status), statuses(:acme_plan_doing)
  end

  test 'advance with nowhere it may go is shown refused, with the nearest status and its reason' do
    project = editorial_project
    story = card(statuses(:editorial_legal_review), workflow_project: project)

    advance = actions(story, actor: users(:two)).primary

    assert_equal statuses(:editorial_scheduled), advance.status
    assert_not_predicate advance, :allowed?
    assert_equal :role_required, advance.refusal.reason
  end

  test 'a full column that blocks is refused, counted as one project’s open cards' do
    statuses(:acme_plan_todo).update!(card_limit: 1, card_limit_blocks: true)
    card(statuses(:acme_plan_todo))

    advance = actions(card(statuses(:acme_triage))).primary
    assert_equal statuses(:acme_plan_doing), advance.status

    moves = actions(card(statuses(:acme_triage))).moves
    move = moves.find { it.status == statuses(:acme_plan_todo) }
    assert_equal :limit_reached, move.refusal.reason
  end

  test 'a closed card has nothing to move' do
    closed = card(statuses(:acme_build_doing))
    Card::Close.call(card: closed, outcome: outcomes(:acme_shipped), actor: users(:one))

    panel = actions(closed.reload)
    assert_nil panel.primary
    assert_empty panel.pauses
    assert_empty panel.moves
  end

  test 'a card without a position has no actions even when its workflow has destinations' do
    story = Card.new(project: @project, organisation: organisations(:acme), creator: users(:one))
    def story.current_state = nil

    panel = actions(story)
    assert_nil panel.primary
    assert_empty panel.moves
    assert_empty panel.pauses
  end

  test 'a limit warning still lets the panel offer Advance' do
    target = statuses(:acme_plan_todo)
    target.update!(card_limit: 1, card_limit_blocks: false)
    card(target)

    advance = actions(card(statuses(:acme_triage))).primary
    assert_equal target, advance.status
    assert_predicate advance, :allowed?
  end

  # --- Pause and Resume -------------------------------------------------------------------------

  test 'pause lists every Waiting status for an In progress card' do
    waiting = Status.create!(workflow: workflows(:acme_delivery), name: 'Blocked',
                             category: :waiting, colour: 'red', position: 99)

    pauses = actions(card(statuses(:acme_build_doing))).pauses
    assert_equal [statuses(:acme_on_hold), waiting], pauses.map(&:status)
    assert pauses.all?(&:allowed?)

    assert_empty actions(card(statuses(:acme_plan_todo))).pauses
  end

  test 'resume returns a paused card to the In progress status it was paused from' do
    paused = card(statuses(:acme_build_doing))
    Card::Move.call(card: paused, to: statuses(:acme_on_hold), actor: users(:one))

    resume = actions(paused.reload).primary
    assert_equal :resume, resume.verb
    assert_equal statuses(:acme_build_doing), resume.status
  end

  test 'a concurrent move out of Waiting cannot change the captured Resume destination' do
    doing = statuses(:acme_build_doing)
    waiting = statuses(:acme_on_hold)
    story = card(doing)
    assert_predicate Card::Move.call(card: story, to: waiting, actor: users(:one)), :ok?
    panel = actions(story.reload)

    move = Card::Move.call(card: Card.find(story.id), to: doing, actor: users(:one))
    assert_predicate move, :ok?
    assert_equal waiting, panel.moves.find(&:current?).status
    assert_equal :resume, panel.primary.verb
    assert_equal doing, panel.primary.status
  end

  test 'resume offers no status of a workflow the card has since left' do
    story = card(statuses(:acme_build_doing))
    waiting = workflows(:acme_editorial).statuses.create!(name: 'Parked', category: 'waiting',
                                                          colour: 'grey', position: 99)
    story.record_transition!(waiting.id)

    assert_nil actions(story.reload).primary
  end

  test 'resume falls back to advance when the status it was paused from is archived' do
    paused = card(statuses(:acme_plan_doing))
    Card::Move.call(card: paused, to: statuses(:acme_on_hold), actor: users(:one))
    statuses(:acme_plan_doing).update!(archived_at: Time.current)
    statuses(:acme_on_hold).update!(position: 0)

    primary = actions(paused.reload).primary
    assert_equal :advance, primary.verb
    assert_equal statuses(:acme_plan_todo), primary.status
  end

  # --- Move to ----------------------------------------------------------------------------------

  test 'a new destination cannot appear allowed before the panel has its rules' do
    story = card(statuses(:acme_plan_todo))
    panel = actions(story)
    target = Status.create!(workflow: story.workflow, name: 'Approval', category: :in_progress,
                            colour: 'blue', position: 90, requires_assignee: true)

    assert_not_includes panel.moves.map(&:status), target
    fresh = actions(story).moves.find { it.status == target }
    assert_equal :assignee_required, fresh.refusal.reason
  end

  test 'a concurrent move cannot change the source partway through a panel render' do
    story = card(statuses(:acme_plan_todo))
    panel = actions(story)
    move = Card::Move.call(card: Card.find(story.id), to: statuses(:acme_plan_doing),
                           actor: users(:one))
    assert_predicate move, :ok?

    assert_equal statuses(:acme_plan_todo), panel.moves.find(&:current?).status
    assert_equal statuses(:acme_plan_doing), panel.primary.status
    assert_empty panel.pauses
  end

  test 'the panel query count does not grow with the number of destinations' do
    story = card(statuses(:acme_plan_todo))
    initial = panel_queries(story)
    24.times do |index|
      Status.create!(workflow: story.workflow, name: "Limited #{index}", category: :in_progress,
                     position: 40 + index, colour: 'red', card_limit: 1, card_limit_blocks: true)
    end

    assert_operator panel_queries(story), :<=, initial + 3
  end

  test 'move to lists every live status in board order, marking the current one' do
    story = card(statuses(:acme_plan_doing))
    statuses(:acme_plan_todo).update!(requires_assignee: true)

    moves = actions(story).moves
    assert_equal workflows(:acme_delivery).statuses.active.in_board_order.to_a, moves.map(&:status)
    assert_equal [statuses(:acme_plan_doing)], moves.select(&:current?).map(&:status)
    assert_equal :assignee_required,
                 moves.find { it.status == statuses(:acme_plan_todo) }.refusal.reason
  end

  private

    def panel_queries(story)
      count = 0
      counter = ->(event) { count += 1 if event.payload[:sql].match?(/\bSELECT\b/i) }
      ActiveSupport::Notifications.subscribed(counter, 'sql.active_record') do
        panel = actions(Card.find(story.id))
        panel.primary
        panel.pauses
        panel.moves.each { it.status.label }
      end
      count
    end
end
