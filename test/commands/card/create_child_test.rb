# frozen_string_literal: true

require 'test_helper'

class Card::CreateChildTest < ActiveSupport::TestCase
  setup do
    @project = Project.create!(name: 'Mag', organisation: organisations(:acme),
                               default_workflow: workflows(:acme_editorial))
    @parent = Card.create!(title: 'Improve booking', type: :feature, creator: users(:one),
                           organisation: organisations(:acme))
  end

  def create(parent: @parent, **attributes)
    @child = Card.new(title: 'Booking form', type: :chore, **attributes)
    Card::CreateChild.call(card: parent, actor: users(:two), child: @child)
  end

  test "creates the card in the parent's organisation, unassigned, and links it" do
    assert_predicate create, :ok?

    child = @parent.children.sole
    assert_equal [organisations(:acme), users(:two), nil],
                 [child.organisation, child.creator, child.assignee]
    assert_equal %w[set_parent], child.events.pluck(:action)
    assert_equal %w[add_child], @parent.events.pluck(:action)
  end

  test 'a workflow the project offers is kept, at its entry status' do
    ProjectWorkflow.create!(project: @project, workflow: workflows(:acme_delivery))
    create(project: @project, starting_workflow_id: workflows(:acme_delivery).id)

    assert_equal workflows(:acme_delivery).entry_status, @child.status
  end

  test "a workflow the project does not offer gives way to the project's default" do
    create(project: @project, starting_workflow_id: workflows(:acme_delivery).id)

    assert_equal workflows(:acme_editorial).entry_status, @child.reload.status
  end

  test "with no project and no valid choice, it starts on the organisation's default" do
    create(starting_workflow_id: workflows(:personal_one_todo).id)

    assert_equal organisations(:acme).default_workflow.entry_status, @child.reload.status
  end

  test 'a refused link saves no card, and keeps what was typed' do
    top = Card.create!(title: 'Top', type: :bug, creator: users(:one),
                       organisation: organisations(:acme))
    Card::SetParent.call(card: @parent, actor: users(:one), parent: top)

    chosen = workflows(:acme_delivery).id
    result = assert_no_difference(['Card.count', 'CardEvent.count', 'Transition.count']) do
      create(starting_workflow_id: chosen)
    end

    assert_equal :parent_is_a_child, result.reason
    assert_predicate @child, :new_record?
    assert_equal ['Booking form', chosen], [@child.title, @child.starting_workflow_id]
    assert_equal [result.message], @child.errors.full_messages
  end

  test 'a project deleted meanwhile is refused, and what was typed is kept' do
    project_id = @project.id
    Projects::Destroy.call(project: @project, actor: nil)

    assert_equal :project_missing, create(project_id:).reason
    assert_equal 'Booking form', @child.title
    assert_predicate @child, :new_record?
  end

  test 'a parent title that looks like an interpolation is shown as it is' do
    title = ['Fix %', '{name} in emails'].join
    @parent.update!(title:)
    Card::SetParent.call(card: @parent, actor: users(:one), parent: Card.create!(
      title: 'Top', type: :bug, creator: users(:one), organisation: organisations(:acme)
    ))
    create

    assert_includes @child.errors.full_messages.sole, title
  end

  test 'an assignee given is not kept' do
    create(assignee: users(:one))
    assert_nil @child.reload.assignee
  end

  test 'an invalid card is refused with its reasons, and links nothing' do
    assert_equal :invalid, create(title: '').reason
    assert_predicate @child.errors[:title], :any?
    assert_empty @parent.children
  end
end
