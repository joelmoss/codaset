# frozen_string_literal: true

require 'application_system_test_case'

# The card panel's workflow actions in a real browser (#86): the walkthroughs the prototype was
# tested against, on the templates themselves, and Undo — offered after a move, running the
# opposite move, and saying why when the rules now refuse it.
class CardPanelTest < ApplicationSystemTestCase
  setup do
    @organisation = Organisation.create!(name: 'Acme', creator: ada)
    OrganisationMembership.create!(user: ada, organisation: @organisation)
  end

  def ada = @ada ||= User.create!(email_address: 'ada.lovelace@example.com')

  def project_on(template)
    workflow = Workflow.create_from_template!(template, organisation: @organisation)
    Project.create!(name: workflow.name, organisation: @organisation, default_workflow: workflow)
  end

  # Assigned unless said otherwise, because Support desk's Open admits only an assigned card, as in
  # the prototype.
  def card_on(project, title, label, assignee: ada)
    status = project.default_workflow.statuses.includes(:stage).find { it.label == label }
    Card.create!(title:, type: :feature, creator: ada, organisation: @organisation, project:,
                 assignee:, state: status.id)
  end

  def open_card(card)
    sign_in(page, ada)
    visit card_path(card)
    assert_selector 'sync-stream[data-sync-status="live"]'
  end

  def panel = find('section[aria-labelledby="card-panel-title"]')

  def status_badge = find('header [data-colour]')

  test 'support desk: pause on the customer, resume to Open, advance past Waiting to Resolved' do
    ticket = card_on(project_on(:support), 'Printer on fire', 'Open')
    open_card(ticket)

    panel.click_on 'Pause in Waiting on customer'
    assert_selector 'header', text: 'waiting on customer'
    assert_no_selector 'button[data-verb="pause"]'

    panel.click_on 'Resume in Open'
    assert_selector 'header', text: 'open'

    # Advance from Open skips both Waiting statuses.
    panel.click_on 'Advance to Resolved'
    assert_selector 'header', text: 'resolved'
    assert_text 'This card has finished the workflow.'
    assert_equal 'Resolved', ticket.reload.status.name
  end

  test 'staged delivery: advance across a stage; a Done mid-stage is not the end' do
    work = card_on(project_on(:staged_delivery), 'Payments', 'Plan · Doing')
    open_card(work)

    panel.click_on 'Advance to Plan · Done'
    assert_selector 'header', text: 'plan · done'
    assert_no_text 'This card has finished the workflow.'

    panel.click_on 'Advance to Build · To do'
    assert_selector 'header', text: 'build · to do'
    assert_equal 'Build · To do', work.reload.status_label
  end

  test 'undo moves the card back, and history keeps both moves' do
    ticket = card_on(project_on(:support), 'Refund', 'Open')
    open_card(ticket)

    panel.click_on 'Advance to Resolved'
    within('card-undo') { click_on 'Undo' }

    assert_selector 'header', text: 'open'
    assert_text 'Undone, back to'
    assert_equal(%w[Open Resolved Open], ticket.reload.transitions.map { it.status.name })
  end

  test 'an undo the rules refuse says why, and moves nothing' do
    ticket = card_on(project_on(:support), 'Refund', 'Open', assignee: nil)
    open_card(ticket)

    panel.click_on 'Advance to Resolved'
    assert_selector 'card-undo'
    within('card-undo') { click_on 'Undo' }

    assert_text I18n.t('commands.refused.assignee_required', status: 'Open')
    assert_equal 'Resolved', ticket.reload.status.name
  end

  test 'a refused move is disabled in the panel with its reason' do
    project = project_on(:support)
    project.default_workflow.statuses.find_by!(name: 'Resolved').update!(requires_assignee: true)
    open_card(card_on(project, 'Unowned', 'Open', assignee: nil))

    reason = I18n.t('commands.refused.assignee_required', status: 'Resolved')
    assert_selector 'button[data-verb="advance"][disabled]', text: 'Advance to Resolved'
    assert panel.has_text?(reason)

    panel.find('summary', text: 'Move to…').click
    assert_selector 'details button[disabled]', text: 'Resolved'
  end
end
