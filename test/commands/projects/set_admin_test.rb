# frozen_string_literal: true

require 'test_helper'

# Making a member an admin of one project. User one is Acme's admin and user two a plain member.
class Projects::SetAdminTest < ActiveSupport::TestCase
  setup do
    @acme = organisations(:acme)
    @project = Project.create!(name: 'Roadrunner', organisation: @acme)
    @other = Project.create!(name: 'Coyote', organisation: @acme)
    @member = users(:two)
  end

  def set(user, admin, actor: users(:one), project: @project)
    Projects::SetAdmin.call(project:, actor:, user_id: user.id, admin:)
  end

  test "a project's admin runs that project, and nothing else in the organisation" do
    assert_not @project.admin?(@member)
    2.times { assert_predicate set(@member, true), :ok? }

    assert @project.admin?(@member)
    assert @project.manages_workflows?(@member)
    assert_not @other.admin?(@member)
    assert_not @acme.admin?(@member)
    assert_not @acme.manages_workflows?(@member)

    assert_predicate set(@member, false), :ok?
    assert_not @project.admin?(@member)
  end

  test 'may name others, and stop being one, without being an admin of the organisation' do
    third = User.create!(email_address: 'third@example.com')
    OrganisationMembership.create!(user: third, organisation: @acme)
    set(@member, true)

    assert_predicate set(third, true, actor: @member), :ok?
    assert_predicate set(@member, false, actor: @member), :ok?
    assert_equal :not_project_admin, set(@member, true, actor: @member).reason
    assert_equal :not_project_admin, set(third, true, actor: third, project: @other).reason
  end

  test "an organisation's admin is one of every project, whatever is set here" do
    set(users(:one), true)
    set(users(:one), false)

    assert @project.admin?(users(:one))
  end

  test 'only a member of the organisation can be one, and only while they are' do
    stranger = User.create!(email_address: 'stranger@example.com')
    assert_equal :member_missing, set(stranger, true).reason
    foreign = organisation_memberships(:two_globex)
    assert_not ProjectAdmin.new(project: @project, organisation_membership: foreign).valid?

    set(@member, true)
    organisation_memberships(:two_acme).destroy!
    assert_not @project.admin?(@member)
    OrganisationMembership.create!(user: @member, organisation: @acme)
    assert_not @project.admin?(@member)
  end

  test 'may choose which of the workflows the project uses, and delete it, but no other' do
    set(@member, true)
    add = lambda do |project|
      Projects::AddWorkflow.call(project:, actor: @member,
                                 workflow_id: workflows(:acme_editorial).id)
    end

    assert_predicate add.call(@project), :ok?
    assert_equal :not_project_workflow_manager, add.call(@other).reason
    assert_equal :delete_project_needs_admin,
                 Projects::Destroy.call(project: @other, actor: @member).reason
    assert_predicate Projects::Destroy.call(project: @project, actor: @member), :ok?
  end
end
