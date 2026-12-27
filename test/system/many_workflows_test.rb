# frozen_string_literal: true

require 'application_system_test_case'

# #87 end to end: a project using "Bug triage" and "Delivery" shows both boards and its cards by
# category, and a reorder on the organisation-wide board is the order on the project's board,
# because each status has one card order shared by every board that shows it (ADR 0004).
class ManyWorkflowsSystemTest < ApplicationSystemTestCase
  BUG_TRIAGE = [%w[New triage], %w[Confirmed not_started], %w[Fixing in_progress],
                ['Waiting on reporter', 'waiting'], %w[Fixed done]].freeze
  DELIVERY = [%w[Backlog not_started], %w[Building in_progress], %w[Shipped done]].freeze

  setup do
    @organisation = Organisation.create!(name: 'Acme', creator: ada)
    OrganisationMembership.create!(user: ada, organisation: @organisation)
    OrganisationMembership.create!(user: grace, organisation: @organisation)

    @triage = workflow('Bug triage', BUG_TRIAGE)
    @delivery = workflow('Delivery', DELIVERY)
    @platform = Project.create!(name: 'Platform', organisation: @organisation,
                                default_workflow: @triage)
    @platform.project_workflows.create!(workflow: @delivery)
    @mobile = Project.create!(name: 'Mobile', organisation: @organisation,
                              default_workflow: @delivery)
  end

  def ada = @ada ||= User.create!(email_address: 'ada.lovelace@example.com')
  def grace = @grace ||= User.create!(email_address: 'grace.hopper@example.com')

  def workflow(name, statuses)
    workflow = Workflow.create!(organisation: @organisation, name:)
    statuses.each_with_index do |(status, category), index|
      workflow.statuses.create!(name: status, category:, position: index + 1,
                                colour: Status::DEFAULT_COLOURS.fetch(category.to_sym))
    end
    workflow
  end

  def status(workflow, name) = workflow.statuses.find_by!(name:)

  def card(title, status, project:, position:)
    Card.create!(title:, type: :feature, creator: ada, organisation: @organisation, project:,
                 state: status.id, starting_workflow_id: status.workflow_id,
                 board_position: position)
  end

  def column_titles(session = page) = session.all('kanban-column h3').map { it[:textContent].strip }

  # A real drag on to the top edge of a card, which the board reads as "before it".
  def drop_before(card, title)
    target = Card.find_by!(title:)
    page.driver.with_playwright_page do |playwright|
      playwright.drag_and_drop("#card-#{card.id}", "#card-#{target.id}",
                               targetPosition: { x: 20, y: 2 })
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

  def titles_in(session, status)
    session.all("#dropzone-#{status.id} [data-card-id] h4").map { it.text.strip }
  end

  test 'a project with Bug triage and Delivery shows both boards and its cards by category' do
    card('Login loops', status(@triage, 'Fixing'), project: @platform, position: 1)
    card('Ship the API', status(@delivery, 'Building'), project: @platform, position: 1)
    sign_in(page, ada)

    visit cards_path(project_id: @platform.id)
    assert_selector 'h1', text: 'Platform — Bug triage'
    assert_equal ['New', 'Confirmed', 'Fixing', 'Waiting on reporter', 'Fixed'], column_titles
    assert_text 'Login loops'

    within('nav[aria-label="Board"]') { click_link 'Delivery' }
    assert_selector 'h1', text: 'Platform — Delivery'
    assert_equal %w[Backlog Building Shipped], column_titles
    assert_text 'Ship the API'

    within('nav[aria-label="Board"]') { click_link 'By category' }
    assert_selector 'nav[aria-label=Layout] a[aria-current=page]', text: 'By category'
    within('#category-in_progress') do
      assert_text 'Login loops'
      assert_text 'Ship the API'
    end
  end

  test 'reordering on the organisation-wide board changes the order on the project board' do
    building = status(@delivery, 'Building')
    card('First', building, project: @platform, position: 1)
    card('Theirs', building, project: @mobile, position: 2)
    last = card('Last', building, project: @platform, position: 3)

    sign_in(second_session, grace)
    second_session.visit cards_path(project_id: @platform.id, workflow_id: @delivery.id)
    second_session.assert_selector 'sync-stream[data-sync-status="live"]'
    assert_equal %w[First Last], titles_in(second_session, building)

    sign_in(page, ada)
    visit cards_path(workflow_id: @delivery.id, across: 'organisation')
    assert_selector 'sync-stream[data-sync-status="live"]'
    assert_equal %w[First Theirs Last], titles_in(page, building)

    # Between another project's cards: the anchor is a Mobile card, which only the shared order
    # can place a Platform card against.
    drop_before(last, 'Theirs')
    assert(eventually { Card.uncached { Card.where(id: last.id).pick(:board_position) } == 2 })
    page.assert_selector "#dropzone-#{building.id} [data-card-id]:nth-child(2)", text: 'Last'

    # Then on the top edge of First: before it, and so first on the project's board too.
    drop_before(last, 'First')

    assert_selector "#dropzone-#{building.id} [data-card-id]:first-child", text: 'Last'
    second_session.assert_selector "#dropzone-#{building.id} [data-card-id]:first-child",
                                   text: 'Last'
    assert_equal %w[Last First], titles_in(second_session, building)
  end

  # The organisation-wide board names each card's project, and it subscribes through the same
  # parameterless Sync::BoardChannel as every other board, so a rename has to reach it on the
  # organisation's board stream rather than only on the project's own.
  test 'renaming a project shows on an open organisation-wide board, with no reload' do
    card('Ship the app', status(@delivery, 'Building'), project: @mobile, position: 1)
    sign_in(page, ada)
    visit cards_path(workflow_id: @delivery.id, across: 'organisation')
    assert_selector 'sync-stream[data-sync-status="live"]'
    assert_selector "#card-#{Card.last.id}", text: 'Mobile'

    @mobile.update!(name: 'Handheld')

    assert_selector "#card-#{Card.last.id}", text: 'Handheld'
  end

  # The switcher renders from the project's workflows, so a workflow added elsewhere has to arrive
  # in the refetch the write's signal triggers, as the board's columns do.
  test "adding a workflow to a project shows in an open board's switcher, with no reload" do
    hiring = workflow('Hiring', DELIVERY)
    sign_in(page, ada)
    visit cards_path(project_id: @platform.id)
    assert_selector 'sync-stream[data-sync-status="live"]'
    assert_no_selector 'nav[aria-label="Board"] a', text: 'Hiring'

    Projects::AddWorkflow.call(project: @platform, actor: nil, workflow_id: hiring.id)

    within('nav[aria-label="Board"]') { assert_link 'Hiring' }
  end

  # A board opened without a workflow shows the project's default, so changing the default changes
  # what it resolves to, and the heading and Edit workflow link have to follow the columns.
  test "changing a project's default renames an open default board's heading, with no reload" do
    sign_in(page, ada)
    visit cards_path(project_id: @platform.id)
    assert_selector 'sync-stream[data-sync-status="live"]'
    assert_selector 'h1', text: 'Bug triage'

    Projects::SetDefaultWorkflow.call(project: @platform, actor: nil, workflow_id: @delivery.id)

    assert_selector 'h1', text: "#{@platform.name} — Delivery"
    assert_link 'Edit workflow', href: workflow_path(@delivery)
  end

  test 'the move preview follows the status chosen and holds Move card until it differs' do
    card = Card.create!(title: 'Fix login', type: :bug, creator: ada, organisation: @organisation,
                        project: @platform, state: status(@triage, 'Fixing').id,
                        starting_workflow_id: @triage.id)
    sign_in(page, ada)
    visit relocation_card_path(card)
    assert_selector '[data-relocation-to]', text: /\Afixing\z/i
    assert_selector 'button[aria-disabled=true]', text: 'Move card'

    select 'Fixed (Done)', from: 'Status in Bug triage'

    assert_selector '[data-relocation-to]', text: /\Afixed\z/i
    assert_no_selector 'button[aria-disabled]', text: 'Move card'
    click_button 'Move card'
    assert_equal 'Fixed', card.reload.status.name
  end

  test 'Move card and Cancel sit on one line' do
    card = Card.create!(title: 'Fix login', type: :bug, creator: ada, organisation: @organisation,
                        project: @platform, state: status(@triage, 'Fixing').id,
                        starting_workflow_id: @triage.id)
    sign_in(page, ada)
    visit relocation_card_path(card)

    centres = evaluate_script(<<~JS)
      [...document.querySelectorAll('form[data-relocation-preview] :is(button[type=submit], a)')]
        .map((el) => { const r = el.getBoundingClientRect(); return r.top + r.height / 2 })
    JS
    assert_equal 2, centres.size
    assert_in_delta centres.first, centres.last, 0.5
  end
end
