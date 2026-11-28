# frozen_string_literal: true

require 'test_helper'

# The organisation setting that opens workflow management to every member (ADR 0004).
class Organisations::SetMembersManageWorkflowsTest < ActiveSupport::TestCase
  setup do
    @acme = organisations(:acme)
  end

  def set(enabled, actor:)
    Organisations::SetMembersManageWorkflows.call(organisation: @acme, actor:, enabled:)
  end

  test 'an admin opens workflow management to every member, and closes it again' do
    assert_predicate set(true, actor: users(:one)), :ok?
    assert @acme.reload.manages_workflows?(users(:two))

    assert_predicate set(false, actor: users(:one)), :ok?
    assert_not @acme.reload.manages_workflows?(users(:two))
  end

  test 'only an admin may change it, even while it lets every member manage workflows' do
    @acme.update!(members_manage_workflows: true)

    result = set(false, actor: users(:two))

    assert_equal :not_admin, result.reason
    assert_predicate @acme.reload, :members_manage_workflows?
  end

  test 'every open editor and board in the organisation is told, since who may edit changed' do
    Sync::Buffer.discard!
    Sync::Store.current.clear!
    stream = Sync::Streams.for_organisation_board(@acme.id)

    set(true, actor: users(:one))

    assert_not_nil Sync::Stream.head([stream])[stream]
  end
end
