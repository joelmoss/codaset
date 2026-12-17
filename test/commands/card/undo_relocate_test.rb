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

  # Relocates the card, and answers what the undo bar would carry back: the command's token.
  def relocate(project:, status: nil)
    result = Card::Relocate.call(card: @card, actor: users(:one), project:, status:)
    assert_predicate result, :ok?
    result.value.to_h
  end

  def undo(fields, actor: users(:one))
    Card::Undo.call(card: @card, actor:, action: 'relocate', **fields)
  end

  test 'undoing a relocation puts the card back in its project, workflow and status' do
    fields = relocate(project: @elsewhere, status: statuses(:acme_build_doing))
    relocated = @card.reload.current_transition

    result = undo(fields)

    assert_predicate result, :ok?
    @card.reload
    assert_equal @platform, @card.project
    assert_equal fixing, @card.status
    assert_equal relocated.id, @card.current_transition.metadata['undo_of']
  end

  # Everything Card::Relocate will lock, taken first in the one order (ADR 0005) — both workflows,
  # shared, both projects, both statuses, then the card — so an undo and a move
  # cannot deadlock, and the relocation it runs asks for nothing new.
  test 'undoing a relocation locks what the relocation needs, in the one order' do
    fields = relocate(project: @elsewhere, status: statuses(:acme_build_doing))
    locks = locks_taken { undo(fields) }

    assert_equal [@platform.id, @elsewhere.id].sort, locks[2, 2].map(&:second)
    assert_equal([['workflows', 'FOR SHARE'], ['workflows', 'FOR SHARE'],
                  ['projects', 'FOR NO KEY UPDATE'], ['projects', 'FOR NO KEY UPDATE'],
                  ['statuses', 'FOR NO KEY UPDATE'],
                  ['statuses', 'FOR NO KEY UPDATE'], ['cards', 'FOR UPDATE']],
                 locks.first(7).map { [it.first, it.last] })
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

    assert_nil fields[:project_id]
    assert_predicate undo(fields), :ok?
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

  # Back in the project the relocation put it in, but by way of another: the card's history has
  # moved on, so "back to where it was" is no longer this relocation's to say.
  test 'a card relocated away and back again since is not pulled back' do
    second = Project.create!(name: 'Second', organisation: organisations(:acme),
                             default_workflow: @triage)
    third = Project.create!(name: 'Third', organisation: organisations(:acme),
                            default_workflow: @triage)
    fields = relocate(project: second)
    Card::Relocate.call(card: @card, actor: users(:two), project: third)
    Card::Relocate.call(card: @card, actor: users(:two), project: second)

    assert_equal :undo_stale, undo(fields).reason
    assert_equal second, @card.reload.project
  end

  # Deleting the project detaches the card, which is a step in its history like any relocation:
  # the undo would otherwise pull the now-unfiled card back into the project it left.
  test 'a card whose project was deleted since is not pulled back' do
    fields = relocate(project: @elsewhere, status: statuses(:acme_build_doing))
    assert_predicate Projects::Destroy.call(project: @elsewhere, actor: users(:one)), :ok?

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
