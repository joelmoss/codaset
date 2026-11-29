# frozen_string_literal: true

require 'test_helper'

# Who holds a workflow's roles in its organisation (ADR 0004), set by an admin through the editor.
# Scheduled admits only Legal, which user one holds in Acme and user two does not.
class Workflows::RoleHoldersTest < ActiveSupport::TestCase
  setup do
    @workflow = workflows(:acme_editorial)
    @legal = roles(:editorial_legal)
    @admin = users(:one)
    @member = users(:two)
  end

  def set_holder(user, held:, actor: @admin, role: @legal)
    Workflows::SetRoleHolder.call(workflow: @workflow, actor:, role_id: role.id,
                                  user_id: user.id, held:)
  end

  def may_schedule?(user)
    project = Project.find_or_create_by!(name: 'Mag', organisation: organisations(:acme),
                                         default_workflow: @workflow)
    card = Card.create!(title: 'Piece', type: :feature, creator: @admin, project:,
                        organisation: organisations(:acme),
                        state: statuses(:editorial_legal_review).id)
    Workflow::Rules.new(@workflow, actor: user).check(card, statuses(:editorial_scheduled)).ok?
  end

  test 'a member made a holder may move cards into a status that admits the role' do
    assert_not may_schedule?(@member)

    result = set_holder(@member, held: true)

    assert_predicate result, :ok?
    assert may_schedule?(@member)
    assert_equal I18n.t('workflow_events.set_role_holder.on', role: 'Legal',
                                                              person: 'two@example.com'),
                 @workflow.events.first.description
  end

  test 'releasing a holder takes the role away, and the history says so' do
    assert_predicate set_holder(@admin, held: false), :ok?

    assert_not may_schedule?(@admin)
    assert_equal I18n.t('workflow_events.set_role_holder.off', role: 'Legal',
                                                               person: 'one@example.com'),
                 @workflow.events.first.description
  end

  test 'holding a role twice, or releasing one never held, changes nothing' do
    assert_predicate set_holder(@admin, held: true), :ok?
    assert_predicate set_holder(@member, held: false), :ok?

    assert_equal([@admin], @legal.role_holders.map { it.organisation_membership.user })
  end

  test "only someone who manages the organisation's workflows may change who holds a role" do
    result = set_holder(@member, held: true, actor: @member)

    assert_equal :not_workflow_manager, result.reason
    assert_not may_schedule?(@member)
  end

  test "a person outside the workflow's organisation cannot hold its roles" do
    outsider = User.create!(email_address: 'outsider@example.com')

    result = set_holder(outsider, held: true)

    assert_equal :holder_not_a_member, result.reason
  end

  test 'a removed role cannot be given to anyone' do
    @legal.update!(archived_at: Time.current)

    assert_equal :role_missing, set_holder(@member, held: true).reason
  end
end
