# frozen_string_literal: true

# Builds the two workflows #87 is specified against — "Bug triage" and "Delivery" — in an
# organisation, and a project using both.
module WorkflowsTestHelper
  BUG_TRIAGE = [%w[New triage], %w[Confirmed not_started], %w[Fixing in_progress],
                ['Waiting on reporter', 'waiting'], %w[Fixed done]].freeze
  DELIVERY = [%w[Backlog not_started], %w[Building in_progress], %w[Shipped done]].freeze

  def build_workflow(name, statuses, organisation: organisations(:acme))
    workflow = Workflow.create!(organisation:, name:)
    statuses.each_with_index do |(status, category), index|
      workflow.statuses.create!(name: status, category:, position: index + 1,
                                colour: Status::DEFAULT_COLOURS.fetch(category.to_sym))
    end
    workflow.outcomes.create!(name: 'Done', success: true, position: 1)
    workflow
  end

  def bug_triage(organisation: organisations(:acme))
    build_workflow('Bug triage', BUG_TRIAGE, organisation:)
  end

  def delivery(organisation: organisations(:acme))
    build_workflow('Delivery', DELIVERY, organisation:)
  end

  # A project using Bug triage (its default) and Delivery.
  def two_workflow_project(name = 'Platform', triage: bug_triage, delivery_workflow: delivery)
    project = Project.create!(name:, organisation: triage.organisation, default_workflow: triage)
    project.project_workflows.create!(workflow: delivery_workflow)
    project
  end

  def status_named(workflow, name) = workflow.statuses.find_by!(name:)
end
