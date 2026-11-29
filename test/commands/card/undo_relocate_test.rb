# frozen_string_literal: true

require 'test_helper'

# Undoing a relocation (ADR 0004): Card::Relocate back to the project, workflow and status the card
# came from, through the same rules, and only while the card is still where the relocation put it.
class Card::UndoRelocateTest < ActiveSupport::TestCase
  setup do
    @triage = bug_triage
    @delivery = delivery
    @platform = two_workflow_project(triage: @triage, delivery_workflow: @delivery)
    @elsewhere = Project.create!(name: 'Elsewhere', organisation: organisations(:acme))
    @card = Card.create!(title: 'Card', type: :bug, creator: users(:one), project: @platform,
                         organisation: organisations(:acme), state: fixing.id,
                         starting_workflow_id: @triage.id)
  end

  def fixing = status_named(@triage, 'Fixing')

  # Relocates the card, and answers what the undo bar would carry back.
  def relocate(project:, status: nil)
    from = { project_id: @card.project_id, status_id: @card.current_state }
    result = Card::Relocate.call(card: @card, actor: users(:one), project:, status:)
    assert_predicate result, :ok?
    { **from, moved_project_id: project&.id, transition_id: @card.reload.current_transition.id }
  end

  def undo(fields, actor: users(:one))
    Card::Undo.call(card: @card, actor:, action: 'relocate', **fields)
  end

  test 'undoing a relocation puts the card back in its project, workflow and status' do
    fields = relocate(project: @elsewhere, status: statuses(:acme_build_doing))

    result = undo(fields)

    assert_predicate result, :ok?
    @card.reload
    assert_equal @platform, @card.project
    assert_equal fixing, @card.status
    assert_equal fields[:transition_id], @card.current_transition.metadata['undo_of']
  end

  # Card::Move's order — both statuses, then the card — so an undo and a move cannot deadlock.
  test 'undoing a relocation locks both statuses before the card' do
    fields = relocate(project: @elsewhere, status: statuses(:acme_build_doing))
    locks = []
    callback = lambda do |*, payload|
      sql = payload[:sql]
      locks << [sql[/FROM "(\w+)"/, 1], sql[/FOR (NO KEY )?UPDATE/]] if sql.include?(' FOR ')
    end

    ActiveSupport::Notifications.subscribed(callback, 'sql.active_record') { undo(fields) }

    assert_equal ([['statuses', 'FOR NO KEY UPDATE']] * 2) + [['cards', 'FOR UPDATE']],
                 locks.first(3)
  end

  test 'undoing a relocation that kept the status puts the card back in its project' do
    other = Project.create!(name: 'Other', organisation: organisations(:acme),
                            default_workflow: @triage)
    fields = relocate(project: other)

    assert_predicate undo(fields), :ok?
    assert_equal @platform, @card.reload.project
    assert_equal fixing, @card.status
  end

  test 'a card relocated out of no project goes back to no project' do
    @card.update!(project: nil)
    fields = relocate(project: @elsewhere, status: statuses(:acme_build_doing))

    assert_predicate undo(fields.merge(project_id: nil)), :ok?
    assert_nil @card.reload.project
    assert_equal fixing, @card.status
  end

  test 'a card that has moved since is not pulled back' do
    fields = relocate(project: @elsewhere, status: statuses(:acme_build_doing))
    Card::Move.call(card: @card, to: statuses(:acme_build_done), actor: users(:two))

    assert_equal :undo_stale, undo(fields).reason
    assert_equal statuses(:acme_build_done), @card.reload.status
  end

  test 'a card relocated again to another project since is not pulled back' do
    other = Project.create!(name: 'Other', organisation: organisations(:acme),
                            default_workflow: @triage)
    fields = relocate(project: other)
    Card::Relocate.call(card: @card, actor: users(:two), project: nil)

    assert_equal :undo_stale, undo(fields).reason
    assert_nil @card.reload.project
  end

  test 'an undo the rules now refuse says why, and changes nothing' do
    fields = relocate(project: @elsewhere, status: statuses(:acme_build_doing))
    fixing.update!(requires_assignee: true)

    assert_equal :assignee_required, undo(fields).reason
    assert_equal @elsewhere, @card.reload.project
  end

  test 'an undo back to a project that is gone, or a status archived since, is refused' do
    fields = relocate(project: @elsewhere, status: statuses(:acme_build_doing))

    assert_equal :project_missing, undo(fields.merge(project_id: SecureRandom.uuid)).reason
    fixing.update!(archived_at: Time.current)
    assert_equal :status_missing, undo(fields).reason
    assert_equal @elsewhere, @card.reload.project
  end
end
