# frozen_string_literal: true

require 'application_system_test_case'

# The prototype's hiring walkthrough, with real role holders (ADR 0004): anyone moves candidates
# between interview stages, but only a hiring manager makes an offer. Priya created Northwind, so
# she is its admin, and she makes herself the hiring manager in the editor's Roles panel. Ana is a
# member, so she can't change the workflow, and the board refuses her the offer.
class WorkflowHiringTest < ApplicationSystemTestCase
  setup do
    @organisation = Organisation.create!(name: 'Northwind', creator: priya)
    OrganisationMembership.create!(user: priya, organisation: @organisation)
    OrganisationMembership.create!(user: ana, organisation: @organisation)

    @workflow = Workflow.create_from_template!(:hiring, organisation: @organisation)
    manager = Workflows::AddRole.call(workflow: @workflow, actor: priya,
                                      name: 'Hiring manager').value
    Workflows::SetStatusRoles.call(workflow: @workflow, actor: priya, status_id: status('Offer').id,
                                   role_ids: [manager.id])
    @manager = manager
    @project = Project.create!(name: 'Senior designer hire', organisation: @organisation,
                               default_workflow: @workflow)
    @lena = Card.create!(title: 'Lena Fischer', type: :feature, creator: priya,
                         organisation: @organisation, project: @project,
                         state: status('Final interview').id)
  end

  def priya = @priya ||= User.create!(email_address: 'priya.shah@example.com')
  def ana = @ana ||= User.create!(email_address: 'ana.ruiz@example.com')

  def status(name) = @workflow.statuses.find_by!(name:)
  def column(name) = "#dropzone-#{status(name).id}"
  def board_path = cards_path(project_id: @project.id)
  def role_row = "#role-#{@manager.id}"

  def open_board(session, user)
    sign_in(session, user)
    session.visit board_path
    session.assert_selector 'sync-stream[data-sync-status="live"]'
  end

  def drag(session, card, to:)
    session.driver.with_playwright_page do |page|
      page.drag_and_drop("#card-#{card.id}", column(to))
    end
  end

  def eventually(seconds: 5)
    deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + seconds
    until (result = yield)
      break if Process.clock_gettime(Process::CLOCK_MONOTONIC) > deadline

      sleep 0.05
    end
    result
  end

  test 'Ana is refused at Offer; Priya, the hiring manager, makes the offer' do
    sign_in(page, priya)
    visit workflow_path(@workflow)
    assert_selector 'sync-stream[data-sync-status="live"]'
    within(role_row) { click_on priya.email_address }
    assert_selector "#{role_row} [data-holder-chip][aria-pressed=true]", text: priya.email_address

    open_board(second_session, ana)
    drag(second_session, @lena, to: 'Offer')

    second_session.assert_text I18n.t('commands.refused.role_required',
                                      roles: 'Hiring manager', status: 'Offer')
    second_session.assert_selector "#{column('Final interview')} #card-#{@lena.id}"

    visit board_path
    assert_selector 'sync-stream[data-sync-status="live"]'
    drag(page, @lena, to: 'Offer')

    assert_selector "#{column('Offer')} #card-#{@lena.id}"
    assert(eventually { @lena.reload.status == status('Offer') })
  end

  test 'Ana sees the editor read-only until Priya lets every member manage workflows' do
    sign_in(page, ana)
    visit workflow_path(@workflow)
    assert_selector '[data-read-only]', text: I18n.t('workflows.read_only')
    assert_selector 'fieldset[data-editable][disabled]'

    sign_in(second_session, priya)
    second_session.visit settings_organisation_path(@organisation, 'workflows')
    second_session.click_on 'Every member can manage workflows'
    second_session.assert_text I18n.t('flash.organisation_workflow_settings.update.on')

    # Ana's open editor hears of it and unlocks, without a reload.
    assert_no_selector '[data-read-only]'
    within(role_row) { click_on ana.email_address }
    assert_selector "#{role_row} [data-holder-chip][aria-pressed=true]", text: ana.email_address
  end

  test 'Priya makes Ana an admin and Ana can edit the workflow, until Priya takes it away again' do
    sign_in(page, ana)
    visit workflow_path(@workflow)
    assert_selector 'sync-stream[data-sync-status="live"]'
    assert_selector 'fieldset[data-editable][disabled]'

    sign_in(second_session, priya)
    second_session.visit settings_organisation_path(@organisation, 'members')
    second_session.within("[data-member='#{ana.id}']") { second_session.click_on 'Make admin' }
    second_session.assert_text I18n.t('flash.organisation_members.update.on',
                                      person: ana.email_address)

    # Ana's open editor hears of it and unlocks, without a reload.
    assert_no_selector '[data-read-only]'
    assert_selector 'fieldset[data-editable]:not([disabled])'

    second_session.within("[data-member='#{ana.id}']") { second_session.click_on 'Remove admin' }
    second_session.assert_text I18n.t('flash.organisation_members.update.off',
                                      person: ana.email_address)

    assert_selector '[data-read-only]', text: I18n.t('workflows.read_only')
    assert_selector 'fieldset[data-editable][disabled]'
  end
end
