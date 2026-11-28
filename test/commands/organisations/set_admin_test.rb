# frozen_string_literal: true

require 'test_helper'

# Making a member of an organisation an admin, or stopping them being one (ADR 0004).
class Organisations::SetAdminTest < ActiveSupport::TestCase
  setup do
    @acme = organisations(:acme)
  end

  def set(user, admin, actor: users(:one), organisation: @acme)
    Organisations::SetAdmin.call(organisation:, actor:, user_id: user.id, admin:)
  end

  test 'an admin promotes a member, who then manages workflows, and demotes them again' do
    assert_predicate set(users(:two), true), :ok?
    assert @acme.reload.manages_workflows?(users(:two))

    assert_predicate set(users(:two), false), :ok?
    assert_not @acme.reload.manages_workflows?(users(:two))
  end

  test 'a promoted admin may demote the one who promoted them' do
    set(users(:two), true)

    assert_predicate set(users(:one), false, actor: users(:two)), :ok?
    assert_not @acme.reload.admin?(users(:one))
  end

  test 'only an admin may promote or demote' do
    assert_equal :not_admin, set(users(:two), true, actor: users(:two)).reason
    assert_not @acme.reload.admin?(users(:two))
  end

  test 'the last admin cannot demote themselves' do
    result = set(users(:one), false)

    assert_equal :last_admin, result.reason
    assert @acme.reload.admin?(users(:one))
  end

  test 'only a member of the organisation can be made an admin' do
    stranger = User.create!(email_address: 'stranger@example.com')

    assert_equal :member_missing, set(stranger, true).reason
  end

  test 'a personal organisation has nobody to promote, and its user stays admin' do
    result = set(users(:one), false, organisation: organisations(:personal_one))

    assert_equal :personal_organisation, result.reason
    assert organisations(:personal_one).admin?(users(:one))
  end

  test 'every open workflow editor in the organisation is told, since who may edit changed' do
    Sync::Buffer.discard!
    Sync::Store.current.clear!
    stream = Sync::Streams.for_organisation_board(@acme.id)

    set(users(:two), true)

    assert_not_nil Sync::Stream.head([stream])[stream]
  end
end
