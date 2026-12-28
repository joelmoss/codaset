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

  def assert_status(label)
    assert_selector '#card-panel-actions summary [data-colour]', text: label
  end

  test 'details link to the original issue separately from the editable description' do
    card = card_on(project_on(:support), 'Printer on fire', 'Open')
    url = 'https://github.com/example/printing/issues/42'
    dataset = Dataset.create!(imported_at: Time.current)
    card.create_source!(dataset:, provider: 'github', scope: 'example/printing',
                        external_id: '42', url:)
    open_card(card)
    within('aside') { assert_link 'example/printing#42', href: url }
  end

  test 'an imported closure has one starting point followed by local activity' do
    card = card_on(project_on(:support), 'Printer on fire', 'Open')
    dataset = Dataset.create!(imported_at: 2.days.ago)
    card.update!(closed_at: dataset.imported_at, closed_at_unknown: true,
                 outcome: card.workflow.outcomes.first, created_at: 1.year.ago)
    card.create_source!(dataset:, provider: 'shortcut', scope: 'example', external_id: '42',
                        initial_status: 'Open', url: 'https://app.shortcut.com/example/story/42')
    open_card(card)

    assert_selector "aside time[datetime='#{card.created_at.iso8601}']"
    assert_text I18n.t('cards.timeline.closure_undated', outcome: card.outcome.name)
    assert_no_text 'Moved here'
    assert_selector '[data-timeline-entry]', count: 1
    within('[data-timeline-entry="import"]') do
      assert_text I18n.t('cards.timeline.imported', provider: 'Shortcut')
      assert_text 'Open'
      assert_selector "time[datetime='#{dataset.imported_at.iso8601}']"
      assert_no_selector 'button'
    end
    panel.click_on 'Reopen'
    assert_selector '[data-timeline-entry="reopen"]'
    assert_selector '[data-timeline-entry="import"]:last-child'
    assert_no_text I18n.t('cards.timeline.created')
  end

  test 'support desk: pause on the customer, resume to Open, advance past Waiting to Resolved' do
    card = card_on(project_on(:support), 'Printer on fire', 'Open')
    open_card(card)

    panel.find('summary').click
    panel.click_on 'Pause in Waiting on customer'
    assert_status 'Waiting on customer'
    assert_no_selector 'button[data-verb="pause"]', visible: :all

    panel.click_on 'Resume in Open'
    assert_status 'Open'

    # Advance from Open skips both Waiting statuses.
    panel.click_on 'Advance to Resolved'
    assert_status 'Resolved'
    assert_text I18n.t('cards.panel.finished')
    assert_equal 'Resolved', card.reload.status.name
  end

  test 'staged delivery: advance across a stage; a Done mid-stage is not the end' do
    work = card_on(project_on(:staged_delivery), 'Payments', 'Plan · Doing')
    open_card(work)

    panel.click_on 'Advance to Plan · Done'
    assert_status 'Plan · Done'
    assert_no_text I18n.t('cards.panel.finished')

    panel.click_on 'Advance to Build · To do'
    assert_status 'Build · To do'
    assert_equal 'Build · To do', work.reload.status_label
  end

  test 'undo moves the card back, and history keeps both moves' do
    card = card_on(project_on(:support), 'Refund', 'Open')
    open_card(card)

    panel.click_on 'Advance to Resolved'
    within('card-undo') { click_on 'Undo' }

    assert_status 'Open'
    assert_text I18n.t('cards.timeline.undo_move')
    assert_equal(%w[Open Resolved Open], card.reload.transitions.map { it.status.name })
  end

  test 'an undo the rules refuse says why, and moves nothing' do
    card = card_on(project_on(:support), 'Refund', 'Open', assignee: nil)
    open_card(card)

    panel.click_on 'Advance to Resolved'
    assert_selector 'card-undo'
    within('card-undo') { click_on 'Undo' }

    assert_text I18n.t('commands.refused.assignee_required', status: 'Open')
    assert_equal 'Resolved', card.reload.status.name
  end

  test 'a refused move is disabled in the panel with its reason' do
    project = project_on(:support)
    project.default_workflow.statuses.find_by!(name: 'Resolved').update!(requires_assignee: true)
    open_card(card_on(project, 'Unowned', 'Open', assignee: nil))

    reason = I18n.t('commands.refused.assignee_required', status: 'Resolved')
    assert_selector 'button[data-verb="advance"][disabled]', text: 'Advance to Resolved'
    assert panel.has_text?(reason)

    panel.find('summary').click
    assert_selector 'details button[disabled]', text: 'Resolved'
  end

  test 'picking a parent by keyboard, and progress that follows the child in another browser' do
    project = project_on(:support)
    parent = card_on(project, 'Improve booking', 'Open')
    child = card_on(project, 'Booking form', 'Open')
    sign_in(second_session, ada)
    second_session.visit card_path(parent)
    second_session.assert_selector 'sync-stream[data-sync-status="live"]'

    open_card(child)
    click_on I18n.t('cards.parent.set')
    fill_in I18n.t('cards.picker.search'), with: "improve\n"
    assert_current_path edit_card_parent_path(child, q: 'improve')
    find("#choose-#{parent.id}").send_keys(:enter)

    assert_selector 'main header p', text: "#{I18n.t('cards.parent.child_of')} Improve booking"
    second_session.assert_text I18n.t('cards.children.progress', closed: 0, total: 1)
    panel.find('summary').click
    panel.click_on 'Solved'
    second_session.assert_text I18n.t('cards.children.progress', closed: 1, total: 1)

    second_session.click_link 'Edit card'
    second_session.fill_in 'Title', with: 'Rework booking'
    second_session.click_button 'Save changes'
    assert_selector 'main header p', text: "#{I18n.t('cards.parent.child_of')} Rework booking"
  end

  test 'creating a child, then adding a card that exists, from the parent' do
    project = project_on(:support)
    parent = card_on(project, 'Improve booking', 'Open')
    card_on(project, 'Date picker', 'Open')
    open_card(parent)

    find('summary', text: 'Link cards').click
    click_on I18n.t('cards.children.create')
    fill_in 'Title', with: 'Booking form'
    select 'No project', from: 'Project'
    click_button 'Create card'
    assert_text I18n.t('cards.children.progress', closed: 0, total: 1)

    click_on I18n.t('cards.children.add')
    find('li', text: 'Date picker').click_button
    assert_text I18n.t('cards.children.progress', closed: 0, total: 2)
    assert_equal ['Booking form', 'Date picker'], parent.children.in_child_order.pluck(:title)
  end

  test 'children are reordered by button and by dragging, and the other browser follows' do
    project = project_on(:support)
    parent = card_on(project, 'Improve booking', 'Open')
    children = %w[One Two Three].map do |title|
      card_on(project, title, 'Open').tap { Card::SetParent.call(card: it, actor: ada, parent:) }
    end
    sign_in(second_session, ada)
    second_session.visit card_path(parent)
    second_session.assert_selector 'sync-stream[data-sync-status="live"]'
    # A refresh plays a view transition, which takes the pointer while it runs.
    page.driver.with_playwright_page { it.emulate_media(reducedMotion: 'reduce') }
    open_card(parent)

    down = "move-down-#{children[0].id}"
    2.times { find("##{down}").send_keys(:enter) }
    assert_child_order page, %w[Two Three One]
    assert_equal down, page.evaluate_script('document.activeElement.id')
    assert_selector '#children-status', visible: :all, text: 'position 3 of 3: One'
    assert_child_order second_session, %w[Two Three One]

    drag_child(children[0], onto: children[1])
    assert_child_order page, %w[One Two Three]
    assert_child_order second_session, %w[One Two Three]
    assert_equal %w[One Two Three], parent.children.in_child_order.pluck(:title)
  end

  test 'a child added by mistake is taken back out from the bar on the parent' do
    project = project_on(:support)
    parent = card_on(project, 'Improve booking', 'Open')
    child = card_on(project, 'Booking form that has a rather long title to fit on a phone', 'Open')
    open_card(parent)
    find('summary', text: 'Link cards').click
    click_on I18n.t('cards.children.add')
    fill_in 'q', with: 'form'
    find('[role=search] button').click
    find('li', text: 'Booking form').click_button

    within('card-undo') { click_on I18n.t('cards.panel.undo') }
    assert_text I18n.t('flash.cards.undone')
    assert_current_path card_path(parent)
    assert_no_selector '#children'
    assert_no_link 'Children', href: '#children'
    assert_nil child.reload.parent_id
  end

  def assert_child_order(session, titles)
    session.assert_selector 'card-children ol', text: /#{titles.join('.*')}/m
  end

  # A real pointer, from the handle of one row to just inside the top of another.
  def drag_child(child, onto:)
    page.driver.with_playwright_page do |browser|
      from = browser.locator("#child-#{child.id} [data-handle]").bounding_box
      to = browser.locator("#child-#{onto.id}").bounding_box
      browser.mouse.move(from['x'] + 5, from['y'] + 5)
      browser.mouse.down
      browser.mouse.move(from['x'] + 5, to['y'] + 3, steps: 5)
      browser.mouse.up
    end
  end
end
