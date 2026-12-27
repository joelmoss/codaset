# frozen_string_literal: true

require 'test_helper'

# Deleting a project (Projects::Destroy): its cards are detached, each as a step in its own history,
# in the one lock order (ADR 0005), and only the cards still in the project once each is locked.
class Projects::DestroyTest < ActiveSupport::TestCase
  setup do
    @triage = bug_triage
    @delivery = delivery
    @platform = two_workflow_project(triage: @triage, delivery_workflow: @delivery)
    @elsewhere = Project.create!(name: 'Elsewhere', organisation: organisations(:acme),
                                 default_workflow: @triage)
  end

  def card(status, project: @platform)
    Card.create!(title: 'Card', type: :bug, creator: users(:one), project:,
                 organisation: organisations(:acme), state: status.id,
                 starting_workflow_id: status.workflow_id)
  end

  def destroy(project = @platform, actor: users(:one))
    Projects::Destroy.call(project:, actor:).tap { assert_predicate it, :ok? }
  end

  def detachments(card)
    card.events.where(action: 'relocate').select { it.details['to_project_id'].nil? }
  end

  # The review finding on the old callback: it read the project's cards before locking them, so a
  # card relocated away in that gap was still recorded as leaving this project, and its history
  # moved on, though the detaching UPDATE never touched it.
  test 'a card relocated away the moment its lock is granted is left where it went' do
    moving = card(status_named(@triage, 'Fixing'))
    seq = moving.history_seq
    token = nil
    relocate = lambda do
      result = Card::Relocate.call(card: Card.find(moving.id), actor: users(:two),
                                   project: @elsewhere)
      token = result.value.to_h
    end

    interleaving(Card, relocate) { destroy }

    moving.reload
    assert_equal @elsewhere, moving.project
    assert_empty detachments(moving)
    assert_equal seq + 1, moving.history_seq
    # The relocation is still the card's latest step, so its Undo is judged on what it asks for,
    # not refused as stale: back to a project that is gone now.
    assert_equal token[:seq], moving.history_seq
    undone = Card::Undo.call(card: moving, actor: users(:two), action: 'relocate', **token)
    assert_equal :project_missing, undone.reason
  end

  test 'detaches each card, as a relocation out of the project by the person deleting it' do
    detached = card(status_named(@delivery, 'Building'))
    seq = detached.history_seq

    destroy

    assert_not Project.exists?(@platform.id)
    detached.reload
    assert_nil detached.project
    assert_equal status_named(@delivery, 'Building'), detached.status
    assert_equal seq + 1, detached.history_seq
    event = detachments(detached).sole
    assert_equal users(:one), event.actor
    assert_equal({ 'from_project_id' => @platform.id, 'from_project_name' => 'Platform',
                   'to_project_id' => nil, 'to_project_name' => nil }, event.details)
  end

  test 'refuses a member who is not an admin, even one who may manage workflows' do
    @platform.organisation.update!(members_manage_workflows: true)

    assert_equal :delete_project_needs_admin,
                 Projects::Destroy.call(project: @platform, actor: users(:two)).reason
    assert Project.exists?(@platform.id)
  end

  test 'refuses an actor outside the project organisation, and deletes nothing' do
    stranger = User.create!(email_address: 'stranger@example.com')
    kept = card(status_named(@triage, 'Fixing'))

    assert_equal :not_visible, Projects::Destroy.call(project: @platform, actor: stranger).reason
    assert_equal @platform, kept.reload.project
  end

  # Detaching a card is the command's, with its locks and its history: a project destroyed past it
  # with cards still in it is refused rather than leaving them unfiled with no trace.
  test 'destroying a project with cards outside the command raises' do
    kept = card(status_named(@triage, 'Fixing'))

    assert_raises(ActiveRecord::DeleteRestrictionError) { @platform.destroy! }
    assert_equal @platform, kept.reload.project
  end
end
