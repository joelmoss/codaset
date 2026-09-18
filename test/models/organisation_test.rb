# frozen_string_literal: true

require 'test_helper'

class OrganisationTest < ActiveSupport::TestCase
  test 'requires a creator' do
    org = Organisation.new(name: 'Initech')
    assert_not(org.valid?)
    assert_includes(org.errors[:creator], 'must exist')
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

  test 'a user gets only one personal organisation' do
    duplicate = Organisation.new(name: 'Second', creator: users(:one), personal: true)

    assert_raises(ActiveRecord::RecordNotUnique) { duplicate.save! }
  end

  test 'a shared organisation is still renamable and destroyable' do
    shared = organisations(:globex)

    assert shared.update(name: 'Globex Ltd')
    assert shared.destroy
  end
end
