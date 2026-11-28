# frozen_string_literal: true

require 'test_helper'

class ProjectTest < ActiveSupport::TestCase
  test 'a new project uses its default workflow, its organisation default unless named' do
    project = Project.create!(name: 'New', organisation: organisations(:acme))

    assert_equal workflows(:acme_delivery), project.default_workflow
    assert_equal [workflows(:acme_delivery)], project.workflows.to_a
  end

  test 'a project uses several workflows, its default among them' do
    project = two_workflow_project

    assert_equal ['Bug triage', 'Delivery'], project.workflows.order(:name).map(&:name)
    assert_equal 'Bug triage', project.default_workflow.name
  end

  test 'its default must be a workflow it uses' do
    project = two_workflow_project
    project.default_workflow = workflows(:acme_editorial)

    assert_not project.valid?
    assert_includes project.errors.details[:default_workflow], { error: :not_used }
  end
end
