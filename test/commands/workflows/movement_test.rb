# frozen_string_literal: true

require 'test_helper'

# Movement: free or restricted, the allowed moves one at a time, and the grid's presets.
class Workflows::MovementTest < ActiveSupport::TestCase
  setup do
    @actor = users(:one)
    @editorial = workflows(:acme_editorial)
    @globex = workflows(:globex_kanban)
  end

  # Each organisation's creator, who is its admin.
  def admin_of(workflow) = workflow.organisation.creator

  def run_command(klass, workflow, **)
    klass.call(workflow:, actor: admin_of(workflow), **).tap do |result|
      assert_predicate result, :ok?, -> { "#{klass} refused: #{result.message}" }
    end
  end

  # The moves as [from, to] names, so a failure reads as the grid would.
  def moves(workflow)
    workflow.allowed_moves.reload.includes(:from_status, :to_status)
            .map { [it.from_status.name, it.to_status.name] }.sort
  end

  test 'restricting movement with no moves yet allows everything, so nothing stops at once' do
    run_command(Workflows::SetMovement, @globex, movement: 'restricted')

    assert_predicate @globex.reload, :restricted?
    assert_equal [%w[Backlog Done], ['Backlog', 'In progress'], %w[Done Backlog],
                  ['Done', 'In progress'], ['In progress', 'Backlog'], ['In progress', 'Done']],
                 moves(@globex)
    assert_equal I18n.t('workflow_events.set_movement.restricted'),
                 @globex.events.first.description
  end

  test 'restricting movement again keeps the moves it had' do
    run_command(Workflows::SetMovement, @editorial, movement: 'free')
    run_command(Workflows::SetMovement, @editorial, movement: 'restricted')

    assert_equal 11, moves(@editorial).size
    assert_equal [I18n.t('workflow_events.set_movement.free'),
                  I18n.t('workflow_events.set_movement.restricted')],
                 @editorial.events.reverse.map(&:description)
  end

  test 'a movement that is neither free nor restricted is refused' do
    result = Workflows::SetMovement.call(workflow: @globex, actor: admin_of(@globex),
                                         movement: 'chaotic')

    assert_equal :movement_invalid, result.reason
  end

  test 'a move is allowed or stopped by name, so two people clicking one cell agree' do
    pitches = statuses(:editorial_pitches)
    published = statuses(:editorial_published)

    2.times do
      run_command(Workflows::SetAllowedMove, @editorial, from_status_id: pitches.id,
                                                         to_status_id: published.id, allowed: true)
    end
    assert_includes moves(@editorial), %w[Pitches Published]

    run_command(Workflows::SetAllowedMove, @editorial, from_status_id: pitches.id,
                                                       to_status_id: published.id, allowed: false)
    assert_not_includes moves(@editorial), %w[Pitches Published]
    stopped = I18n.t('workflow_events.set_allowed_move.off', from: 'Pitches', to: 'Published')
    allowed = I18n.t('workflow_events.set_allowed_move.on', from: 'Pitches', to: 'Published')
    assert_equal [stopped, allowed, allowed],
                 @editorial.events.map(&:description)
  end

  test 'a move from a status to itself, or to another workflow, is refused' do
    pitches = statuses(:editorial_pitches)

    same = Workflows::SetAllowedMove.call(workflow: @editorial, actor: @actor, allowed: true,
                                          from_status_id: pitches.id, to_status_id: pitches.id)
    other = Workflows::SetAllowedMove.call(workflow: @editorial, actor: @actor, allowed: true,
                                           from_status_id: pitches.id,
                                           to_status_id: statuses(:globex_done).id)

    assert_equal :move_to_itself, same.reason
    assert_equal :status_missing, other.reason
  end

  test 'next step, or back to any earlier one, follows board order' do
    run_command(Workflows::SetMovePreset, @globex, preset: 'linear')

    assert_equal [['Backlog', 'In progress'], %w[Done Backlog], ['Done', 'In progress'],
                  ['In progress', 'Backlog'], ['In progress', 'Done']], moves(@globex)
    assert_equal I18n.t('workflow_events.set_move_preset.linear'),
                 @globex.events.first.description
  end

  test 'clear stops every move, and allow everything allows every one' do
    run_command(Workflows::SetMovePreset, @editorial, preset: 'none')
    assert_empty moves(@editorial)

    run_command(Workflows::SetMovePreset, @editorial, preset: 'all')
    assert_equal 7 * 6, moves(@editorial).size
    assert_equal [I18n.t('workflow_events.set_move_preset.all'),
                  I18n.t('workflow_events.set_move_preset.none')],
                 @editorial.events.map(&:description)
  end

  test 'an unknown preset is refused' do
    result = Workflows::SetMovePreset.call(workflow: @globex, actor: admin_of(@globex),
                                           preset: 'random')

    assert_equal :preset_invalid, result.reason
  end
end
