# frozen_string_literal: true

require 'application_system_test_case'

# ADR 0003 end to end: the rules live only in Ruby, the board refuses a drag from what the server
# rendered into it, and the server has the last word when the page is out of date.
#
# An editorial-style workflow with restricted movement: each status moves forward one step or back
# one, and Scheduled admits cards only from the Legal role, which Ada holds and Grace does not.
class WorkflowMovesTest < ApplicationSystemTestCase
  STATUSES = ['Pitches', 'Commissioned', 'Drafting', 'Editing', 'Legal review', 'Scheduled',
              'Published'].freeze

  setup do
    @organisation = Organisation.create!(name: 'Acme', creator: ada)
    @ada_membership = OrganisationMembership.create!(user: ada, organisation: @organisation)
    OrganisationMembership.create!(user: grace, organisation: @organisation)

    @workflow = Workflow.create!(organisation: @organisation, name: 'Editorial',
                                 movement: :restricted)
    @statuses = STATUSES.each_with_index.to_h do |name, index|
      [name, @workflow.statuses.create!(name:, category: index.zero? ? :triage : :in_progress,
                                        colour: 'blue', position: index + 1)]
    end
    @statuses.values.each_cons(2) do |from, to|
      @workflow.allowed_moves.create!(from_status: from, to_status: to)
      @workflow.allowed_moves.create!(from_status: to, to_status: from) if to.name != 'Published'
    end
    legal = @workflow.roles.create!(name: 'Legal', position: 1)
    StatusRole.create!(status: status('Scheduled'), role: legal)
    @ada_legal = RoleHolder.create!(role: legal, organisation_membership: @ada_membership)

    @project = Project.create!(name: 'Magazine', organisation: @organisation,
                               default_workflow: @workflow)
  end

  def ada = @ada ||= User.create!(email_address: 'ada.lovelace@example.com')
  def grace = @grace ||= User.create!(email_address: 'grace.hopper@example.com')

  def status(name) = @statuses.fetch(name)
  def board_path = cards_path(project_id: @project.id)
  def column(name) = "#dropzone-#{status(name).id}"

  def story(title, status_name)
    Card.create!(title:, type: :feature, creator: ada, organisation: @organisation,
                 project: @project, state: status(status_name).id)
  end

  def reason(key, **) = I18n.t(key, scope: 'commands.refused', **)

  def open_board(session, user)
    sign_in(session, user)
    session.visit board_path
    session.assert_selector 'sync-stream[data-sync-status="live"]'
    # Counts the board's move requests, so a refusal can be shown to have sent none.
    session.execute_script(<<~JS)
      window.__moves = 0
      const original = window.fetch
      window.fetch = (...args) => {
        if (String(args[0]).endsWith('/move')) window.__moves++
        return original(...args)
      }
    JS
  end

  # A real drag: Playwright's mouse, the browser's own HTML5 drag events.
  def drag(session, card, to:)
    session.driver.with_playwright_page do |page|
      page.drag_and_drop("#card-#{card.id}", column(to))
    end
  end

  def moves_sent(session) = session.evaluate_script('window.__moves')

  def eventually(seconds: 5)
    deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + seconds
    until (result = yield)
      break if Process.clock_gettime(Process::CLOCK_MONOTONIC) > deadline

      sleep 0.05
    end
    result
  end

  test 'a move the workflow does not allow is refused at once, with a reason, sending nothing' do
    draft = story('Long read', 'Drafting')
    open_board(page, ada)

    drag(page, draft, to: 'Scheduled')

    assert_text reason(:not_allowed, from: 'Drafting', to: 'Scheduled')
    assert_selector "#{column('Drafting')} #card-#{draft.id}"
    assert_equal 0, moves_sent(page)
    assert_equal status('Drafting'), draft.reload.status
  end

  test 'dragging a parent into a status that closes it asks first, and can be cancelled' do
    outcome = @workflow.outcomes.create!(name: 'Printed', position: 1)
    status('Editing').update!(closes_with_outcome: outcome)
    parent = story('Long read', 'Drafting')
    child = story('Photo captions', 'Pitches')
    Card::SetParent.call(card: child, actor: ada, parent:)
    open_board(page, ada)

    drag(page, parent, to: 'Editing')
    assert_text I18n.t('cards.confirmation.open_children.one')
    assert_link 'Photo captions'
    click_on I18n.t('cards.confirmation.cancel')
    assert_selector "#{column('Drafting')} #card-#{parent.id}"
    assert_not parent.reload.closed?

    assert_selector 'sync-stream[data-sync-status="live"]'
    drag(page, parent, to: 'Editing')
    click_on I18n.t('cards.confirmation.close')
    assert_current_path card_path(parent)
    assert(eventually { parent.reload.closed? })
    assert_not child.reload.closed?
  end

  test 'Scheduled refuses a viewer without the Legal role, and admits one with it' do
    reviewed = story('Reviewed piece', 'Legal review')

    open_board(page, grace)
    drag(page, reviewed, to: 'Scheduled')

    assert_text reason(:role_required, roles: 'Legal', status: 'Scheduled')
    assert_selector "#{column('Legal review')} #card-#{reviewed.id}"
    assert_equal 0, moves_sent(page)

    open_board(second_session, ada)
    drag(second_session, reviewed, to: 'Scheduled')

    second_session.assert_selector "#{column('Scheduled')} #card-#{reviewed.id}"
    assert_equal 1, moves_sent(second_session)
    # The card lands before the request returns, so wait for the write, not the DOM.
    assert(eventually { reviewed.reload.status == status('Scheduled') })
  end

  test "one browser's move appears in the other, with that card's moves re-rendered" do
    draft = story('Shared piece', 'Drafting')
    open_board(page, ada)
    open_board(second_session, grace)
    refused = -> { JSON.parse(second_session.find("#card-#{draft.id}")['data-refused']) }
    assert_includes refused.call.keys, status('Legal review').id

    drag(page, draft, to: 'Editing')

    second_session.assert_selector "#{column('Editing')} #card-#{draft.id}"
    # From Editing, Legal review is one step on: Grace's board was told, not left to guess.
    assert_not_includes refused.call.keys, status('Legal review').id
    assert_includes refused.call.keys, status('Commissioned').id
  end

  test 'a move that became illegal after the page rendered is refused by the server, and returns' do
    reviewed = story('Late change', 'Legal review')
    open_board(page, ada)

    # A board refresh can still be in flight even after closing its socket. Revoke the role
    # after the browser accepts the drop but before Rails receives the real move request.
    revoke = lambda do |route, _request|
      RoleHolder.connection_pool.with_connection { RoleHolder.where(id: @ada_legal.id).delete_all }
    ensure
      route.continue
    end
    page.driver.with_playwright_page do |browser|
      browser.route("**/cards/#{reviewed.id}/move", revoke, times: 1)
    end
    assert_not_includes JSON.parse(find("#card-#{reviewed.id}")['data-refused']).keys,
                        status('Scheduled').id

    drag(page, reviewed, to: 'Scheduled')

    assert_text reason(:role_required, roles: 'Legal', status: 'Scheduled')
    assert_selector "#{column('Legal review')} #card-#{reviewed.id}"
    assert_equal 1, moves_sent(page)
    assert_equal status('Legal review'), reviewed.reload.status
  end

  test 'a drop offers Undo, and Undo moves the card back on both open boards' do
    draft = story('Second thoughts', 'Drafting')
    open_board(page, ada)
    open_board(second_session, grace)

    drag(page, draft, to: 'Editing')
    second_session.assert_selector "#{column('Editing')} #card-#{draft.id}"

    bar = find('card-undo', text: I18n.t('flash.cards.moved', status: 'Editing'))
    # The bar's own stylesheet came with the board, and it sits outside the synced board.
    assert_equal 'fixed', bar.evaluate_script('getComputedStyle(this).position')
    assert_selector 'sync-stream card-undo', count: 0
    bar.click_on I18n.t('cards.panel.undo')

    assert_text I18n.t('flash.cards.undone')
    assert_no_selector 'card-undo'
    assert_current_path board_path
    assert_selector "#{column('Drafting')} #card-#{draft.id}"
    second_session.assert_selector "#{column('Drafting')} #card-#{draft.id}"
    assert_equal status('Drafting'), draft.reload.status
  end

  test 'an Undo from the board that the rules now refuse says why, and the card stays' do
    draft = story('Too late', 'Drafting')
    open_board(page, ada)
    drag(page, draft, to: 'Editing')
    bar = find('card-undo')
    AllowedMove.where(workflow: @workflow, from_status: status('Editing'),
                      to_status: status('Drafting')).delete_all

    bar.click_on I18n.t('cards.panel.undo')

    assert_text reason(:not_allowed, from: 'Editing', to: 'Drafting')
    assert_no_selector 'card-undo'
    assert_selector "#{column('Editing')} #card-#{draft.id}"
  end

  test 'a move made through the command directly, as the API will, reaches both open boards' do
    draft = story('Via the API', 'Drafting')
    open_board(page, ada)
    open_board(second_session, grace)

    assert_predicate Card::Move.call(card: draft, to: status('Editing'), actor: grace), :ok?

    assert_selector "#{column('Editing')} #card-#{draft.id}"
    second_session.assert_selector "#{column('Editing')} #card-#{draft.id}"
  end
end
