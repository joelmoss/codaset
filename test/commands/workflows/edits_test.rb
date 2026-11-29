# frozen_string_literal: true

require 'test_helper'

class Workflows::EditsTest < ActiveSupport::TestCase
  setup do
    @workflow = workflows(:acme_delivery)
    @actor = users(:one)
  end

  def run_command(klass, **)
    klass.call(workflow: @workflow, actor: @actor, **).tap do |result|
      assert_predicate result, :ok?, -> { "#{klass} refused: #{result.message}" }
    end
  end

  def board = @workflow.statuses.active.in_board_order.map(&:label)

  def acme_card(status)
    Card.create!(title: 'A card', type: :bug, creator: @actor, organisation: organisations(:acme),
                 state: status.id)
  end

  # --- History -------------------------------------------------------------------------------

  test 'every edit reads as a line of the workflow history' do
    status = statuses(:acme_build_doing)
    stage = stages(:acme_build)
    outcome = outcomes(:acme_duplicate)
    edits = [
      [Workflows::RenameWorkflow, { name: 'Delivery' }],
      [Workflows::AddStatus, { name: 'Review', category: 'in_progress', stage_id: nil }],
      [Workflows::RenameStatus, { status_id: status.id, name: 'Building' }],
      [Workflows::RecolourStatus, { status_id: status.id, colour: 'teal' }],
      [Workflows::ChangeStatusCategory, { status_id: status.id, category: 'waiting' }],
      [Workflows::MoveStatus, { status_id: status.id, offset: -1 }],
      [Workflows::SetStatusStage, { status_id: status.id, stage_id: nil }],
      [Workflows::SetStatusFinal, { status_id: statuses(:acme_plan_done).id, final: true }],
      [Workflows::SetStatusClosesWith, { status_id: status.id, outcome_id: outcome.id }],
      [Workflows::DeleteStatus, { status_id: statuses(:acme_on_hold).id, destination_id: nil }],
      [Workflows::AddStage, { name: 'Release' }],
      [Workflows::RenameStage, { stage_id: stage.id, name: 'Make' }],
      [Workflows::MoveStage, { stage_id: stage.id, offset: -1 }],
      [Workflows::RemoveStage, { stage_id: stage.id }],
      [Workflows::SetStages, { enabled: false }],
      [Workflows::AddOutcome, { name: 'Abandoned' }],
      [Workflows::RenameOutcome, { outcome_id: outcome.id, name: 'Dupe' }],
      [Workflows::SetOutcomeSuccess, { outcome_id: outcome.id, success: true }],
      [Workflows::RemoveOutcome, { outcome_id: outcome.id }]
    ]
    edits.each { |klass, params| run_command(klass, **params) }

    events = @workflow.events.reverse
    recorded = events.map { [it.action, it.details.except('status_id', 'destination_id')] }
    assert_equal [
      ['rename_workflow', { 'from' => 'Staged delivery', 'to' => 'Delivery' }],
      ['add_status', { 'category' => 'In progress', 'status' => 'Review' }],
      ['rename_status', { 'from' => 'Doing', 'to' => 'Building' }],
      ['recolour_status', { 'status' => 'Building', 'from' => 'amber', 'to' => 'teal' }],
      ['change_status_category', { 'status' => 'Building', 'from' => 'In progress',
                                   'to' => 'Waiting' }],
      ['move_status', { 'status' => 'Building', 'direction' => 'left' }],
      ['set_status_stage', { 'status' => 'Building', 'stage' => nil, 'variant' => 'off' }],
      ['set_status_final', { 'status' => 'Done', 'variant' => 'on' }],
      ['set_status_closes_with', { 'status' => 'Building', 'outcome' => 'Duplicate',
                                   'variant' => 'on' }],
      ['delete_status', { 'status' => 'On hold', 'destination' => nil, 'count' => 0,
                          'variant' => 'off' }],
      ['add_stage', { 'stage' => 'Release' }],
      ['rename_stage', { 'from' => 'Build', 'to' => 'Make' }],
      ['move_stage', { 'stage' => 'Make', 'direction' => 'up' }],
      ['remove_stage', { 'stage' => 'Make' }],
      ['set_stages', { 'variant' => 'off' }],
      ['add_outcome', { 'outcome' => 'Abandoned' }],
      ['rename_outcome', { 'from' => 'Duplicate', 'to' => 'Dupe' }],
      ['set_outcome_success', { 'outcome' => 'Dupe', 'variant' => 'on' }],
      ['remove_outcome', { 'outcome' => 'Dupe' }]
    ], recorded

    # Each entry reads from its own locale key, rather than the humanised action it falls back to.
    events.each do |event|
      key = ['workflow_events', event.action, event.details['variant']].compact.join('.')
      assert I18n.exists?(key), "#{key} is missing from the locale file"
      assert_equal I18n.t(key, **event.details.symbolize_keys), event.description
    end
  end

  # --- Statuses ------------------------------------------------------------------------------

  test 'a new status goes at the end of the board, or the end of its stage' do
    run_command(Workflows::AddStatus, name: 'Shipped', category: 'done', stage_id: nil)
    assert_equal 'Shipped', board.last

    run_command(Workflows::AddStatus, name: 'Review', category: 'in_progress',
                                      stage_id: stages(:acme_plan).id)
    assert_equal ['Plan · To do', 'Plan · Doing', 'Plan · Done', 'Plan · Review'], board[1..4]
  end

  test 'a new status takes its category colour, and a Done one is final only if none is' do
    run_command(Workflows::AddStatus, name: 'Shipped', category: 'done', stage_id: nil)
    shipped = @workflow.statuses.find_by!(name: 'Shipped')
    assert_equal 'green', shipped.colour
    assert_not_predicate shipped, :final?

    statuses(:acme_build_done).update!(final: false)
    run_command(Workflows::AddStatus, name: 'Released', category: 'done', stage_id: nil)
    assert_predicate @workflow.statuses.find_by!(name: 'Released'), :final?
  end

  test 'changing the category of a status with cards warns with the count and moves nothing' do
    status = statuses(:acme_build_doing)
    card = acme_card(status)
    acme_card(status)

    result = run_command(Workflows::ChangeStatusCategory, status_id: status.id, category: 'waiting')

    assert_equal [[:category_changed_with_cards, { count: 2, status: 'Doing' }]], result.warnings
    assert_predicate status.reload, :waiting?
    assert_equal status, card.reload.status
  end

  test 'a status leaving Done stops being final' do
    status = statuses(:acme_build_done)
    run_command(Workflows::ChangeStatusCategory, status_id: status.id, category: 'in_progress')

    assert_not_predicate status.reload, :final?
  end

  test 'only a Done status can be final' do
    result = Workflows::SetStatusFinal.call(workflow: @workflow, actor: @actor,
                                            status_id: statuses(:acme_triage).id, final: true)
    assert_equal :final_needs_done, result.reason
  end

  test 'statuses reorder freely, across categories and stages' do
    run_command(Workflows::MoveStatus, status_id: statuses(:acme_on_hold).id, offset: -7)
    assert_equal 'On hold', board.first

    result = Workflows::MoveStatus.call(workflow: @workflow, actor: @actor,
                                        status_id: statuses(:acme_on_hold).id, offset: -1)
    assert_equal :cannot_move_further, result.reason
  end

  test 'an edit cannot reach a status of another workflow' do
    result = Workflows::RenameStatus.call(workflow: @workflow, actor: @actor,
                                          status_id: statuses(:globex_done).id, name: 'Mine')
    assert_equal :status_missing, result.reason
    assert_equal 'Done', statuses(:globex_done).reload.name
  end

  # --- Deleting a status ---------------------------------------------------------------------

  test 'deleting a status moves its cards to the chosen one and archives it' do
    on_hold = statuses(:acme_on_hold)
    open_card = acme_card(on_hold)
    closed_card = acme_card(on_hold)
    Card::Close.call(card: closed_card, outcome: outcomes(:acme_wont_do), actor: @actor)

    run_command(Workflows::DeleteStatus, status_id: on_hold.id,
                                         destination_id: statuses(:acme_build_doing).id)

    assert_predicate on_hold.reload, :archived?
    assert_equal statuses(:acme_build_doing), open_card.reload.status
    assert_equal statuses(:acme_build_doing), closed_card.reload.status
    assert_predicate closed_card, :closed?
    assert_equal(['On hold', 'Doing'], open_card.transitions.map { Status.find(it.to_state).name })
  end

  # The status and its destination are locked before its cards are read, the order every card
  # command keeps, so a card moving in either lands first and is moved out with the rest, or finds
  # the status archived and is refused — never archived away with it.
  test 'deleting a status locks it and its destination before reading its cards' do
    on_hold = statuses(:acme_on_hold)
    acme_card(on_hold)
    destination = statuses(:acme_build_doing)
    queries = []
    callback = lambda do |*, payload|
      table = payload[:sql][/FROM "(\w+)"/, 1]
      queries << [table, payload[:sql].include?(' FOR ')] if table
    end

    ActiveSupport::Notifications.subscribed(callback, 'sql.active_record') do
      run_command(Workflows::DeleteStatus, status_id: on_hold.id, destination_id: destination.id)
    end

    status_locks = queries.each_index.select { queries[it] == ['statuses', true] }.first(2)
    first_cards = queries.index { it.first == 'cards' }
    assert_operator status_locks.max, :<, first_cards
  end

  test 'deleting a status with cards needs a destination in the same workflow' do
    on_hold = statuses(:acme_on_hold)
    acme_card(on_hold)

    [[nil, :destination_needed], [on_hold.id, :destination_invalid],
     [statuses(:globex_done).id, :destination_invalid]].each do |destination_id, reason|
      result = Workflows::DeleteStatus.call(workflow: @workflow, actor: @actor,
                                            status_id: on_hold.id, destination_id:)
      assert_equal reason, result.reason
    end
    assert_not_predicate on_hold.reload, :archived?
  end

  test 'the last status cannot be deleted' do
    workflow = workflows(:personal_one_todo)
    Workflows::DeleteStatus.call(workflow:, actor: @actor,
                                 status_id: statuses(:personal_one_done).id, destination_id: nil)
    result = Workflows::DeleteStatus.call(workflow:, actor: @actor,
                                          status_id: statuses(:personal_one_todo).id,
                                          destination_id: nil)

    assert_equal :last_status, result.reason
  end

  # --- Stages --------------------------------------------------------------------------------

  test 'removing a stage keeps its statuses' do
    run_command(Workflows::RemoveStage, stage_id: stages(:acme_plan).id)

    assert_nil statuses(:acme_plan_doing).reload.stage
    assert_not_predicate statuses(:acme_plan_doing), :archived?
  end

  test 'turning stages off ungroups every status; turning them on starts one stage' do
    run_command(Workflows::SetStages, enabled: false)
    assert_empty @workflow.stages.reload
    assert_equal 'Doing', board[2]

    run_command(Workflows::SetStages, enabled: true)
    assert_equal ['Stage 1'], @workflow.stages.reload.map(&:name)
  end

  # --- Outcomes ------------------------------------------------------------------------------

  test 'an outcome a card was closed with is archived; an unused one is deleted' do
    used = outcomes(:acme_wont_do)
    Card::Close.call(card: acme_card(statuses(:acme_build_doing)), outcome: used, actor: @actor)

    run_command(Workflows::RemoveOutcome, outcome_id: used.id)
    run_command(Workflows::RemoveOutcome, outcome_id: outcomes(:acme_duplicate).id)

    assert_predicate used.reload.archived_at, :present?
    assert_not Outcome.exists?(outcomes(:acme_duplicate).id)
  end

  test 'removing an outcome stops statuses closing cards with it' do
    status = statuses(:acme_build_done)
    status.update!(closes_with_outcome: outcomes(:acme_duplicate))

    run_command(Workflows::RemoveOutcome, outcome_id: outcomes(:acme_duplicate).id)

    assert_nil status.reload.closes_with_outcome
  end

  test 'the last outcome cannot be removed' do
    run_command(Workflows::RemoveOutcome, outcome_id: outcomes(:acme_wont_do).id)
    run_command(Workflows::RemoveOutcome, outcome_id: outcomes(:acme_duplicate).id)
    result = Workflows::RemoveOutcome.call(workflow: @workflow, actor: @actor,
                                           outcome_id: outcomes(:acme_shipped).id)

    assert_equal :last_outcome, result.reason
  end
end
