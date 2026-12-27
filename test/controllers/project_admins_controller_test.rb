# frozen_string_literal: true

require 'test_helper'

# The wiring for a project's admins: the list in its settings, params in, Projects::SetAdmin run as
# the signed-in user, back to somewhere they can see. The rules are the command's.
class ProjectAdminsControllerTest < ActionDispatch::IntegrationTest
  setup do
    @acme = organisations(:acme)
    @project = Project.create!(name: 'Roadrunner', organisation: @acme)
    @other = Project.create!(name: 'Coyote', organisation: @acme)
    @admins = settings_organisation_project_path(@acme, @project, 'admins')
  end

  def row(user) = css_select("#admins li[data-member='#{user.id}']").first

  def make_admin(user, admin: '1')
    patch organisation_project_admin_path(@acme, @project, user), params: { admin: }
  end

  test "lists the members, with a button for all but the organisation's admins" do
    sign_in_as(users(:one))
    get @admins

    assert_match(/Organisation admin/, row(users(:one)).text)
    assert_nil row(users(:one)).at_css('button')
    assert_equal 'Make admin', row(users(:two)).at_css('button').text

    make_admin(users(:two))
    assert_redirected_to @admins
    assert_equal I18n.t('flash.project_admins.update.on', person: users(:two).email_address,
                                                          project: 'Roadrunner'), flash[:notice]
    follow_redirect!
    assert_equal 'Remove admin', row(users(:two)).at_css('button').text
  end

  test "a project's admin has all of its settings, and no other project's" do
    sign_in_as(users(:one))
    make_admin(users(:two))
    sign_in_as(users(:two))

    get edit_organisation_project_path(@acme, @project)
    assert_select 'main nav a', count: 4
    patch organisation_project_path(@acme, @project), params: { project: { name: 'Beep' } }
    assert_equal 'Beep', @project.reload.name
    # The header's cog is offered project by project.
    assert_select "a[aria-label='Edit Coyote']", count: 0
    get organisation_project_path(@acme, @project)
    assert_select "a[aria-label='Edit Beep']", count: 1
    assert_select "a[aria-label='Edit Coyote']", count: 0

    get edit_organisation_project_path(@acme, @other)
    assert_response :not_found

    # Stepping down leaves nothing in the settings to go back to.
    make_admin(users(:two), admin: '0')
    assert_redirected_to organisation_project_path(@acme, @project)
    get @admins
    assert_response :not_found
  end

  test 'anyone else is refused, with the reason' do
    sign_in_as(users(:two))
    make_admin(users(:two))

    assert_redirected_to organisation_project_path(@acme, @project)
    assert_equal I18n.t('commands.refused.not_project_admin'), flash[:alert]
    assert_not @project.admin?(users(:two))
  end
end
