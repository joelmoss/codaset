# frozen_string_literal: true

require 'test_helper'

class Workflow::TemplateTest < ActiveSupport::TestCase
  test 'the nine workflows the prototype settled on are all templates' do
    assert_equal %i[simple_todo team_kanban staged_delivery software support sales hiring
                    editorial approval], Workflow::Template::ALL.keys
  end

  test 'builds statuses in board order, with stages, colours and a final Done' do
    workflow = Workflow.create_from_template!(:staged_delivery, organisation: organisations(:acme))
    statuses = workflow.statuses.in_board_order.includes(:stage).to_a

    assert_equal 'Triage', statuses.first.name
    assert_equal 'Plan · To do', statuses.second.label
    assert_equal 'slate', statuses.last.colour
    assert_equal ['Release · Done'], statuses.select(&:final?).map(&:label)
  end

  test 'a status that closes arriving cards names one of the workflow outcomes' do
    workflow = Workflow.create_from_template!(:sales, organisation: organisations(:acme))
    signed = workflow.statuses.find_by!(name: 'Signed')

    assert_equal 'Won', signed.closes_with_outcome.name
    assert_equal workflow, signed.closes_with_outcome.workflow
  end
end

class Workflow::TemplateRulesTest < ActiveSupport::TestCase
  def build(key) = Workflow.create_from_template!(key, organisation: organisations(:acme))

  test 'editorial restricts movement to its path, and only Legal schedules' do
    workflow = build(:editorial)
    scheduled = workflow.statuses.find_by!(name: 'Scheduled')
    drafting = workflow.statuses.find_by!(name: 'Drafting')
    moves = workflow.allowed_moves.where(from_status: drafting).map { it.to_status.name }

    assert_predicate workflow, :restricted?
    assert_equal %w[Commissioned Editing], moves.sort
    assert_equal ['Legal'], scheduled.roles.map(&:name)
  end

  test 'approval restricts movement, and only an Approver approves' do
    workflow = build(:approval)

    assert_predicate workflow, :restricted?
    assert_equal ['Approver'], workflow.statuses.find_by!(name: 'Approved').roles.map(&:name)
    assert_equal 6, workflow.allowed_moves.count
  end

  test 'team kanban limits In progress to 3 and Review to 2' do
    limits = build(:team_kanban).statuses.where.not(card_limit: nil).pluck(:name, :card_limit)

    assert_equal [['In progress', 3], ['Review', 2]], limits.sort
  end

  test 'software, flat needs an assignee for In progress, and hiring a hiring manager at Offer' do
    assert_predicate build(:software).statuses.find_by!(name: 'In progress'), :requires_assignee?
    assert_equal ['Hiring manager'],
                 build(:hiring).statuses.find_by!(name: 'Offer').roles.map(&:name)
  end
end
