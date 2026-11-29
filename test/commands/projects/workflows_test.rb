# frozen_string_literal: true

require 'test_helper'

# Which workflows a project uses (ADR 0004): one or more, a default among them, and cards moved
# first, with a preview, when the project stops using one.
class Projects::WorkflowsTest < ActiveSupport::TestCase
  setup do
    @triage = bug_triage
    @delivery = delivery
    @platform = two_workflow_project(triage: @triage, delivery_workflow: @delivery)
  end

  def card(status, project: @platform, closed: false)
    card = Card.create!(title: 'Card', type: :bug, creator: users(:one), project:,
                        organisation: organisations(:acme), state: status.id,
                        starting_workflow_id: status.workflow_id)
    card.update!(closed_at: Time.current, outcome: status.workflow.outcomes.first) if closed
    card
  end

  def names(project) = project.reload.workflows.order(:name).map(&:name)

  test 'adds a workflow of its organisation to a project' do
    project = Project.create!(name: 'Mag', organisation: organisations(:acme))

    result = Projects::AddWorkflow.call(project:, actor: users(:one),
                                        workflow_id: workflows(:acme_editorial).id)

    assert_predicate result, :ok?
    assert_equal ['Editorial', 'Staged delivery'], names(project)
  end

  test 'refuses a workflow it already uses, or one from another organisation' do
    assert_equal :workflow_in_use,
                 Projects::AddWorkflow.call(project: @platform, actor: users(:one),
                                            workflow_id: @delivery.id).reason
    assert_equal :workflow_missing,
                 Projects::AddWorkflow.call(project: @platform, actor: users(:one),
                                            workflow_id: workflows(:globex_kanban).id).reason
  end

  test 'refuses an actor outside the project organisation' do
    stranger = User.create!(email_address: 'stranger@example.com')

    assert_equal :not_visible,
                 Projects::AddWorkflow.call(project: @platform, actor: stranger,
                                            workflow_id: workflows(:acme_editorial).id).reason
  end

  def as_member(command, **)
    command.call(project: @platform, actor: users(:two), **)
  end

  test 'only those who manage workflows change a project\'s, until the setting opens it to all' do
    editorial = workflows(:acme_editorial).id
    reasons = [as_member(Projects::AddWorkflow, workflow_id: editorial),
               as_member(Projects::SetDefaultWorkflow, workflow_id: @delivery.id),
               as_member(Projects::RemoveWorkflow, workflow_id: @delivery.id)].map(&:reason)

    assert_equal %i[not_project_workflow_manager] * 3, reasons
    assert_equal ['Bug triage', 'Delivery'], names(@platform)

    organisations(:acme).update!(members_manage_workflows: true)

    assert_predicate as_member(Projects::AddWorkflow, workflow_id: editorial), :ok?
    assert_predicate as_member(Projects::SetDefaultWorkflow, workflow_id: @delivery.id), :ok?
  end

  test 'makes another of its workflows the default, moving nothing' do
    fixing = card(status_named(@triage, 'Fixing'))

    result = Projects::SetDefaultWorkflow.call(project: @platform, actor: users(:one),
                                               workflow_id: @delivery.id)

    assert_predicate result, :ok?
    assert_equal @delivery, @platform.reload.default_workflow
    assert_equal 'Fixing', fixing.reload.status.name
  end

  test 'a default must be a workflow the project uses' do
    assert_equal :workflow_unused,
                 Projects::SetDefaultWorkflow.call(project: @platform, actor: users(:one),
                                                   workflow_id: workflows(:acme_editorial).id)
                                             .reason
  end

  test 'previews where each card lands before a workflow is removed' do
    card(status_named(@delivery, 'Building'))
    card(status_named(@delivery, 'Building'))
    card(status_named(@delivery, 'Shipped'))

    plan = Projects::RemoveWorkflow.plan(project: @platform, workflow: @delivery,
                                         replacement: @triage)

    assert_equal([%w[Building Fixing 2], %w[Shipped Fixed 1]],
                 plan.rows.map { [it.from.name, it.to.name, it.count.to_s] })
  end

  test 'removing a workflow moves its cards, open and closed, to the replacement first' do
    building = card(status_named(@delivery, 'Building'))
    shipped = card(status_named(@delivery, 'Shipped'), closed: true)

    result = Projects::RemoveWorkflow.call(project: @platform, actor: users(:one),
                                           workflow_id: @delivery.id, replacement_id: @triage.id)

    assert_predicate result, :ok?
    assert_equal ['Bug triage'], names(@platform)
    assert_equal 'Fixing', building.reload.status.name
    assert_equal 'Fixed', shipped.reload.status.name
    assert_predicate shipped, :closed?
    assert_equal 'workflow_removed', building.current_transition.metadata['source']
  end

  test 'removing the default makes its replacement the default' do
    Projects::RemoveWorkflow.call(project: @platform, actor: users(:one),
                                  workflow_id: @triage.id, replacement_id: @delivery.id)

    assert_equal @delivery, @platform.reload.default_workflow
    assert_equal ['Delivery'], names(@platform)
  end

  test 'replacing its only workflow switches the project to a new one' do
    project = Project.create!(name: 'Solo', organisation: organisations(:acme))
    todo = card(statuses(:acme_plan_todo), project:)

    result = Projects::RemoveWorkflow.call(project:, actor: users(:one),
                                           workflow_id: workflows(:acme_delivery).id,
                                           replacement_id: @delivery.id)

    assert_predicate result, :ok?
    assert_equal ['Delivery'], names(project)
    assert_equal @delivery, project.default_workflow
    assert_equal 'Backlog', todo.reload.status.name
  end

  test 'a project never uses no workflow' do
    project = Project.create!(name: 'Solo', organisation: organisations(:acme))

    assert_equal :replacement_needed,
                 Projects::RemoveWorkflow.call(project:, actor: users(:one),
                                               workflow_id: workflows(:acme_delivery).id).reason
    assert_equal ['Staged delivery'], names(project)
  end

  test 'cards on a removed workflow need somewhere to go' do
    card(status_named(@delivery, 'Building'))

    assert_equal :replacement_needed,
                 Projects::RemoveWorkflow.call(project: @platform, actor: users(:one),
                                               workflow_id: @delivery.id).reason
  end

  test 'only this project cards move' do
    other = Project.create!(name: 'Other', organisation: organisations(:acme),
                            default_workflow: @delivery)
    theirs = card(status_named(@delivery, 'Building'), project: other)

    Projects::RemoveWorkflow.call(project: @platform, actor: users(:one),
                                  workflow_id: @delivery.id, replacement_id: @triage.id)

    assert_equal 'Building', theirs.reload.status.name
  end

  test 'a change signals the project and its organisation boards' do
    Sync::Buffer.discard!
    Sync::Store.current.clear!
    names = [Sync::Streams.for_project(@platform.id),
             Sync::Streams.for_organisation_board(@platform.organisation_id)]

    Projects::AddWorkflow.call(project: @platform, actor: users(:one),
                               workflow_id: workflows(:acme_editorial).id)

    assert(Sync::Stream.head(names).values.all?(&:present?), 'a stream was not bumped')
  end
end
