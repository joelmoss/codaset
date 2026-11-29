# frozen_string_literal: true

require 'test_helper'

class OrganisationTest < ActiveSupport::TestCase
  test 'requires a creator' do
    org = Organisation.new(name: 'Initech')
    assert_not(org.valid?)
    assert_includes(org.errors[:creator], "can't be blank")
  end

  test "Codaset's organisation owns the templates, and nobody created it" do
    template = Workflow::Template.fetch(:hiring).workflow

    assert_predicate template.organisation, :codaset?
    assert_nil template.organisation.creator
    assert_predicate template, :sharing_public?
    assert_empty template.organisation.workflows.where(organisation_default: true)
  end

  test 'a new organisation starts on a linked copy of the template it picked' do
    org = Organisation.create!(name: 'Initech', creator: users(:one), starting_template: 'hiring')

    workflow = org.default_workflow
    assert_equal Workflow::Template.fetch(:hiring).workflow, workflow.source
    assert_predicate workflow, :linked?
  end

  test 'a starting template must be one of the templates' do
    org = Organisation.new(name: 'Initech', creator: users(:one), starting_template: 'nope')

    assert_not org.valid?
    assert_predicate org.errors[:starting_template], :any?
  end

  test 'a new organisation starts on Team kanban as its default workflow' do
    org = Organisation.create!(name: 'Initech', creator: users(:one))

    workflow = org.default_workflow
    assert_equal 'Team kanban', workflow.name
    assert_equal ['Backlog', 'Ready', 'In progress', 'Review', 'Done'],
                 workflow.statuses.in_board_order.map(&:name)
    assert_equal %w[not_started not_started in_progress in_progress done],
                 workflow.statuses.in_board_order.map(&:category)
    assert_equal([['Shipped', true], ["Won't do", false], ['Duplicate', false]],
                 workflow.outcomes.in_order.map { [it.name, it.success] })
  end

  test 'a personal organisation starts on Simple to-do' do
    user = User.create!(email_address: 'new@example.com')

    workflow = user.personal_organisation.default_workflow
    assert_equal 'Simple to-do', workflow.name
    assert_equal Workflow::Template.fetch(:simple_todo).workflow, workflow.source
    assert_equal ['To do', 'Done'], workflow.statuses.in_board_order.map(&:name)
    assert_equal([['Done', true], ['Dropped', false]],
                 workflow.outcomes.in_order.map { [it.name, it.success] })
  end

  test 'lists members through memberships' do
    acme = organisations(:acme)
    assert_includes(acme.members, users(:one))
    assert_includes(acme.members, users(:two))
  end

  test 'a personal organisation cannot be renamed' do
    personal = organisations(:personal_one)

    assert_not personal.update(name: 'Not personal')
    assert personal.errors.added?(:base, :personal_immutable)
    assert_equal Organisation::PERSONAL_NAME, personal.reload.name
  end

  test 'a personal organisation cannot be destroyed' do
    personal = organisations(:personal_one)

    assert_no_difference -> { Organisation.count } do
      assert_not personal.destroy
    end
    assert personal.errors.added?(:base, :personal_immutable)
  end

  # The hole this closes: both guards used to read `personal?`, which is the value just ASSIGNED,
  # so clearing the flag passed its own check and left an ordinary organisation behind — renamable,
  # destroyable, and taking every card with it on the way out.
  test 'the personal flag cannot be cleared, which is what keeps the other guards honest' do
    personal = organisations(:personal_one)

    assert_not personal.update(personal: false)
    assert personal.errors.added?(:personal, :immutable)
    assert_predicate personal.reload, :personal?

    assert_not personal.update(personal: false, name: 'Pwned')
    assert_equal Organisation::PERSONAL_NAME, personal.reload.name
  end

  test 'a shared organisation cannot be promoted to personal either' do
    shared = organisations(:globex)

    assert_not shared.update(personal: true)
    assert shared.errors.added?(:personal, :immutable)
  end

  # The rename guard is scoped to the name so it cannot fail a save that changes nothing — an
  # autosave, a future column, or a bare `valid?` should not come back saying "cannot be renamed".
  test 'a personal organisation still saves when nothing changed' do
    personal = organisations(:personal_one)

    assert_predicate personal, :save
    assert_empty personal.errors
  end

  test 'a user gets only one personal organisation' do
    duplicate = Organisation.new(name: 'Second', creator: users(:one), personal: true)

    assert_raises(ActiveRecord::RecordNotUnique) { duplicate.save! }
  end

  test 'a shared organisation is still renamable and destroyable' do
    shared = organisations(:globex)

    assert shared.update(name: 'Globex Ltd')
    assert shared.destroy
  end

  test 'only admins manage workflows, unless the organisation opens that to every member' do
    acme = organisations(:acme)

    assert acme.manages_workflows?(users(:one))
    assert_not acme.manages_workflows?(users(:two))

    acme.update!(members_manage_workflows: true)
    assert acme.manages_workflows?(users(:two))
  end

  test 'nobody outside an organisation manages its workflows, whatever the setting' do
    globex = organisations(:globex)
    globex.update!(members_manage_workflows: true)

    assert_not globex.manages_workflows?(users(:one))
    assert_not globex.manages_workflows?(nil)
  end

  test 'in a personal organisation the user is always the admin' do
    user = User.create!(email_address: 'new@example.com')
    user.personal_organisation.organisation_memberships.sole.update!(admin: false)

    assert user.personal_organisation.manages_workflows?(user)
  end
end
