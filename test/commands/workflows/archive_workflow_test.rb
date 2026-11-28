# frozen_string_literal: true

require 'test_helper'

# Archiving a workflow moves its cards to another first (ADR 0004): every project using it, the
# cards with no project, and the organisation default.
class Workflows::ArchiveWorkflowTest < ActiveSupport::TestCase
  setup do
    @triage = bug_triage
    @delivery = delivery
    @platform = two_workflow_project(triage: @triage, delivery_workflow: @delivery)
  end

  def card(status, project: @platform)
    Card.create!(title: 'Card', type: :bug, creator: users(:one), project:,
                 organisation: organisations(:acme), state: status.id,
                 starting_workflow_id: status.workflow_id)
  end

  # As the workflow's organisation's creator, who is its admin.
  def archive(workflow, replacement = nil)
    Workflows::ArchiveWorkflow.call(workflow:, actor: workflow.organisation.creator,
                                    replacement_id: replacement&.id)
  end

  test 'moves every card on it, in every project and none, then archives it' do
    solo = Project.create!(name: 'Solo', organisation: organisations(:acme),
                           default_workflow: @delivery)
    ours = card(status_named(@delivery, 'Building'))
    theirs = card(status_named(@delivery, 'Shipped'), project: solo)
    loose = card(status_named(@delivery, 'Backlog'), project: nil)

    result = archive(@delivery, @triage)

    assert_predicate result, :ok?
    assert_predicate @delivery.reload.archived_at, :present?
    assert_equal(%w[Fixing Fixed Confirmed], [ours, theirs, loose].map { it.reload.status.name })
    assert_equal [@triage], @platform.reload.workflows.to_a
    assert_equal @triage, solo.reload.default_workflow
    assert_equal [@triage], solo.workflows.to_a
    assert_equal 'archive_workflow', @delivery.events.first.action
  end

  test 'the organisation default passes to the replacement' do
    archive(workflows(:acme_delivery), @triage)

    assert_equal @triage, organisations(:acme).reload.default_workflow
  end

  test 'needs a live replacement of the same organisation, other than itself' do
    assert_equal :replacement_needed, archive(@delivery).reason
    assert_equal :replacement_invalid, archive(@delivery, @delivery).reason
    assert_equal :workflow_missing, archive(@delivery, workflows(:globex_kanban)).reason
    assert_nil @delivery.reload.archived_at
  end

  test 'the last live workflow cannot be archived' do
    assert_equal :last_workflow, archive(workflows(:globex_kanban)).reason
  end

  test 'previews where its cards land' do
    card(status_named(@delivery, 'Building'))
    card(status_named(@delivery, 'Building'), project: nil)

    plan = Workflows::ArchiveWorkflow.plan(workflow: @delivery, replacement: @triage)

    rows = plan.rows.map { [it.from.name, it.to.name, it.count] }
    assert_equal [['Building', 'Fixing', 2]], rows
  end
end
