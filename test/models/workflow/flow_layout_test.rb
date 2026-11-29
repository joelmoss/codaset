# frozen_string_literal: true

require 'test_helper'

class Workflow::FlowLayoutTest < ActiveSupport::TestCase
  def layout_for(key, allowed: nil, &)
    workflow = Workflow.create_from_template!(key, organisation: organisations(:acme))
    statuses = workflow.statuses.active.in_board_order.includes(:stage).to_a
    allowed = allowed&.transform_keys { find(statuses, it).id }
                     &.transform_values { |names| names.map { find(statuses, it).id } }
    Workflow::FlowLayout.new(statuses, allowed:)
  end

  def find(statuses, name) = statuses.find { it.name == name }
  def node(layout, name) = layout.nodes.find { it.status.name == name }

  test 'a two-status workflow is one row from Start to Finished' do
    layout = layout_for(:simple_todo)

    assert_equal([[72, 20], [258, 20]], layout.nodes.map { [it.x, it.y] })
    assert_equal 'Done', layout.finish.name
    assert_equal [504, 104], [layout.width, layout.height]
    assert_equal ['M220,52 L253,52', 'M40,52 L67,52', 'M406,52 L432,52'],
                 layout.edges.map(&:path)
    assert_equal %i[start finish], layout.terminals.map(&:kind)
  end

  test 'Advance skips Triage, and Waiting statuses sit on a row of their own' do
    layout = layout_for(:support)

    assert_equal %w[New Open Resolved], layout.spine.map(&:name)
    assert_equal([0, 0, 0, 1, 1], %w[New Open Resolved].push('Waiting on customer',
                                                             'Waiting on vendor')
                                                       .map { node(layout, it).row })
    assert_predicate layout, :bracket?
    labels = layout.edges.filter_map(&:label).map(&:text)
    assert_equal %i[pause resume], labels
  end

  test 'a long name makes every node tall' do
    assert_equal 80, layout_for(:support).node_height
    assert_equal 64, layout_for(:team_kanban).node_height
  end

  test 'a stage change leaves extra room, and each run of a stage is boxed' do
    layout = layout_for(:editorial)

    assert_equal 72 + 148 + 38 + 18, node(layout, 'Commissioned').x
    assert_equal(%w[Write Edit Publish], layout.boxes.map { it.stage.name })
    assert_equal 'Published', layout.finish.name
  end

  test 'restricted movement draws every allowed move, forward and back' do
    layout = layout_for(:approval, allowed: {
                          'Requested' => ['Awaiting approval'],
                          'Awaiting approval' => %w[Approved Requested],
                          'Approved' => ['Ordered'], 'Ordered' => %w[Received Approved],
                          'Received' => []
                        })

    kinds = layout.edges.reject { it.ends.size == 1 }.map(&:kind)
    assert_equal %i[fwd fwd back fwd fwd back], kinds
    assert_predicate layout, :sends_back?
    assert_empty layout.warnings
  end

  test 'restricted movement flags statuses cards cannot leave or reach' do
    layout = layout_for(:team_kanban, allowed: {
                          'Backlog' => ['Ready'], 'Ready' => ['In progress'],
                          'In progress' => [], 'Review' => ['Done'], 'Done' => []
                        })

    assert_equal({ 'In progress' => :no_way_out, 'Review' => :no_way_in },
                 layout.warnings.transform_keys { |id| layout.statuses.find { it.id == id }.name })
  end

  test 'a status that reaches every other folds its arrows into a chip' do
    names = ['Backlog', 'Ready', 'In progress', 'Review', 'Done']
    layout = layout_for(:team_kanban, allowed: names.index_with { names - [it] })

    assert_predicate layout, :all_free?
    assert node(layout, 'Ready').folds_out
    assert_equal(4 * 2, layout.edges.count { it.ends.size == 2 })
  end
end
