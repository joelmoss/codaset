# frozen_string_literal: true

require 'test_helper'

# The wiring for promoting and demoting members: the members list on the organisation's settings,
# params in, Organisations::SetAdmin run as the signed-in user, back to the list with its outcome.
# The rules are the command's.
class OrganisationMembersControllerTest < ActionDispatch::IntegrationTest
  setup do
    @acme = organisations(:acme)
  end

  def members = response.parsed_body.at_css('#members')
  def row(user) = members.at_css("li[data-member='#{user.id}']")

  test 'an admin sees every member, who is an admin, and a button to promote or demote each' do
    sign_in_as(users(:one))
    get settings_organisation_path(@acme, 'members')

    assert_match(/Admin/, row(users(:one)).text)
    assert_equal 'Make admin', row(users(:two)).at_css('button').text.strip
    assert_equal 'Remove admin', row(users(:one)).at_css('button').text.strip
  end

  test 'a member who is not an admin sees the list without its buttons' do
    sign_in_as(users(:two))
    get settings_organisation_path(@acme, 'members')

    assert row(users(:one))
    assert_empty members.css('button')
  end

  test 'a personal organisation lists nobody to promote' do
    sign_in_as(users(:one))
    get settings_organisation_path(organisations(:personal_one), 'members')

    assert_nil members
  end

  test 'an admin promotes a member' do
    sign_in_as(users(:one))

    patch organisation_member_path(@acme, users(:two)), params: { admin: '1' }

    assert_redirected_to settings_organisation_path(@acme, 'members')
    assert_equal I18n.t('flash.organisation_members.update.on',
                        person: users(:two).email_address), flash[:notice]
    assert @acme.reload.admin?(users(:two))
  end

  test 'the last admin is refused demoting themselves, with the reason' do
    sign_in_as(users(:one))

    patch organisation_member_path(@acme, users(:one)), params: { admin: '0' }

    assert_redirected_to settings_organisation_path(@acme, 'members')
    assert_equal I18n.t('commands.refused.last_admin'), flash[:alert]
    assert @acme.reload.admin?(users(:one))
  end

  test 'an organisation you do not belong to is not found' do
    sign_in_as(users(:one))

    patch organisation_member_path(organisations(:globex), users(:two)), params: { admin: '0' }

    assert_response :not_found
  end
end
