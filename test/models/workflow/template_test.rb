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
