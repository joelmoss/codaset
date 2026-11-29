# frozen_string_literal: true

require 'application_system_test_case'

# The end-to-end proof: two people, two browsers, one board.
#
# Everything else in the suite tests a layer. This tests the claim — that a change one person makes
# appears on the other's screen without a reload — and it is the only thing that can, because every
# layer can be right while the whole is broken.
class MultiplayerTest < ApplicationSystemTestCase
  setup do
    @organisation = Organisation.create!(name: 'Acme', creator: alice)
    OrganisationMembership.create!(user: alice, organisation: @organisation)
    OrganisationMembership.create!(user: bob, organisation: @organisation)

    # A board shows one project's workflow, and `board_scope` filters on that project, so a card
    # with no project appears on no board at all. The project uses its organisation's default
    # workflow, Team kanban, which is where `Backlog` and `In progress` come from.
    @project = Project.create!(name: 'Board', organisation: @organisation)
  end

  def alice = @alice ||= User.create!(email_address: 'ada.lovelace@example.com')
  def bob = @bob ||= User.create!(email_address: 'grace.hopper@example.com')

  def board_path = cards_path(project_id: @project.id)

  def status(name) = @project.default_workflow.statuses.find_by!(name:)

  # The dropzone of a status's column, which is keyed on the status id.
  def column(name) = "#dropzone-#{status(name).id} [data-card-id]"

  def card(title, status_name)
    Card.create!(title:, type: :feature, creator: alice, organisation: @organisation,
                 project: @project, state: status(status_name).id)
  end

  # A write attributed to Grace rather than to the test, so the signal carries a real actor.
  def as_bob(&)
    session = Session.create!(user: bob, user_agent: 'sys', ip_address: '127.0.0.1')
    Current.set(session:, &)
  end

  test "a card moved in one browser appears in the other's, with no reload" do
    card('Shared work', 'Backlog')

    sign_in(page, alice)
    visit board_path
    assert_selector 'sync-stream[data-sync-status="live"]'
    assert_selector column('Backlog'), count: 1

    sign_in(second_session, bob)
    second_session.visit board_path
    second_session.assert_selector column('Backlog'), count: 1

    # Bob moves it. Not through a synthetic drag — through the app's own write path, which is what
    # a drop actually does.
    as_bob { Card.first.update!(state: status('In progress').id) }

    # Alice's page has to notice on its own. No reload, no refresh, no polling loop of ours.
    assert_selector column('In progress'), count: 1
    assert_selector column('Backlog'), count: 0
    assert_selector "#count-#{status('In progress').id}", text: '1'
  end

  test 'a second tab in the same browser follows the first instead of subscribing itself' do
    card('Shared work', 'Backlog')

    sign_in(page, alice)
    visit board_path
    assert_selector 'sync-stream[data-sync-status="live"]'
    assert_selector column('Backlog'), count: 1

    page.driver.with_playwright_page do |leader|
      # A second *page*, not a second session. Same browser context means one cookie jar, one Web
      # Locks manager and one BroadcastChannel bus — which is the whole mechanism. The two Capybara
      # sessions the other tests use are two separate contexts, so leader election never runs
      # between them and this path has no other way to be reached.
      follower = leader.context.new_page
      follower.goto(leader.url)
      follower.wait_for_selector(column('Backlog'))

      # The claim, stated directly: two tabs on the same board, one subscription between them.
      held = leader.evaluate(<<~JS)
        navigator.locks.query().then(
          (state) => state.held.filter((lock) => lock.name.startsWith('codaset.sync:')).length
        )
      JS
      assert_equal 1, held, 'both tabs held a lock, so neither is following the other'

      as_bob { Card.first.update!(state: status('In progress').id) }

      # Everything the follower knows about this write arrived over BroadcastChannel from the
      # leader's socket — and it still fetched and morphed its own render, which is what keeps the
      # fragment per-viewer.
      follower.wait_for_selector(column('In progress'))
      assert_empty follower.query_selector_all(column('Backlog'))
    end
  end

  test 'a card page follows its own card, and says so when it is deleted' do
    subject = card('Watch me', 'Backlog')

    sign_in(page, alice)
    visit card_path(subject)
    assert_selector 'sync-stream[data-sync-status="live"]'
    assert_selector 'h1', text: 'Watch me'

    as_bob { subject.update!(title: 'Renamed by Grace') }
    assert_selector 'h1', text: 'Renamed by Grace'

    subject.destroy!

    # Terminal, and specifically not "offline" — retrying a 404 forever while telling someone their
    # network is down is the wrong story twice.
    assert_selector 'sync-stream[data-sync-status="gone"]'
    assert_selector '#sync-status-gone', visible: true
  end

  # The panel refuses a move into a full column whose limit blocks. Another card leaving it frees
  # the slot, and the page hears that on the column's occupancy stream — not its own card's, which
  # did not change, and not the board stream, which a card page does not listen to.
  test 'a card page offers a move into a full column once another card leaves it' do
    status('In progress').update!(card_limit: 1, card_limit_blocks: true)
    watched = card('Waiting its turn', 'Backlog')
    occupant = card('In the way', 'In progress')
    full = "button[name='status_id'][value='#{status('In progress').id}']"

    sign_in(page, alice)
    visit card_path(watched)
    assert_selector 'sync-stream[data-sync-status="live"]'
    assert_selector "#{full}[disabled]", visible: :all

    sign_in(second_session, bob)
    second_session.visit card_path(occupant)
    second_session.find('summary', text: I18n.t('cards.panel.move_to')).click
    second_session.click_on 'Ready'
    second_session.assert_selector 'header', text: 'ready'

    assert_selector "#{full}:not([disabled])", visible: :all
    assert_equal 'Ready', occupant.reload.status.name
  end

  test 'a tab that missed everything catches up on reconnect' do
    card('Before the drop', 'Backlog')

    sign_in(page, alice)
    visit board_path
    assert_selector column('Backlog'), count: 1

    # Sever the socket, the way a laptop lid does. The tab keeps its DOM and its held head id.
    page.execute_script('window.__sync = document.querySelector("sync-stream")')
    page.execute_script(<<~JS)
      const consumer = globalThis[Symbol.for('codaset.sync.consumer')]
      window.__closed = true
      consumer.connection.webSocket.close()
    JS

    as_bob { Card.first.update!(state: status('Done').id) }

    # No signal could have reached it. What brings it back is the `heads` transmit every connection
    # opens with: the ids differ from the ones it holds, which is an ordinary mismatch.
    assert_selector column('Done'), count: 1, wait: 15
  end
end
