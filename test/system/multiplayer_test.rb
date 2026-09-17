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
    # with no project appears on no board at all. Creating the project copies the system pipelines
    # into it, which is where `dev` comes from.
    @project = Project.create!(name: 'Board', organisation: @organisation)
  end

  def alice = @alice ||= User.create!(email_address: 'ada.lovelace@example.com')
  def bob = @bob ||= User.create!(email_address: 'grace.hopper@example.com')

  # The board defaults to the first pipeline by position (`plan`), so every visit names the one
  # these tests actually use.
  def pipeline = @pipeline ||= @project.pipelines.find_by!(name: 'dev')
  def board_path = cards_path(project_id: @project.id, pipeline_id: pipeline.id)

  # A position is a pipeline plus a lane, and the two always travel together.
  def card(title, lane)
    Card.create!(title:, type: :feature, creator: alice, organisation: @organisation,
                 project: @project)
        .tap { move_card(it, 'dev', lane) }
  end

  # A write attributed to Grace rather than to the test, so the signal carries a real actor.
  def as_bob(&)
    session = Session.create!(user: bob, user_agent: 'sys', ip_address: '127.0.0.1')
    Current.set(session:, &)
  end

  test "a card moved in one browser appears in the other's, with no reload" do
    card('Shared work', 'todo')

    sign_in(page, alice)
    visit board_path
    assert_selector 'sync-stream[data-sync-status="live"]'
    assert_selector '#dropzone-todo [data-card-id]', count: 1

    sign_in(second_session, bob)
    second_session.visit board_path
    second_session.assert_selector '#dropzone-todo [data-card-id]', count: 1

    # Bob moves it. Not through a synthetic drag — through the app's own write path, which is what
    # a drop actually does.
    as_bob { move_card(Card.first, 'dev', 'doing') }

    # Alice's page has to notice on its own. No reload, no refresh, no polling loop of ours.
    assert_selector '#dropzone-doing [data-card-id]', count: 1
    assert_selector '#dropzone-todo [data-card-id]', count: 0
    assert_selector '#count-doing', text: '1'
  end

  test 'a second tab in the same browser follows the first instead of subscribing itself' do
    card('Shared work', 'todo')

    sign_in(page, alice)
    visit board_path
    assert_selector 'sync-stream[data-sync-status="live"]'
    assert_selector '#dropzone-todo [data-card-id]', count: 1

    page.driver.with_playwright_page do |leader|
      # A second *page*, not a second session. Same browser context means one cookie jar, one Web
      # Locks manager and one BroadcastChannel bus — which is the whole mechanism. The two Capybara
      # sessions the other tests use are two separate contexts, so leader election never runs
      # between them and this path has no other way to be reached.
      follower = leader.context.new_page
      follower.goto(leader.url)
      follower.wait_for_selector('#dropzone-todo [data-card-id]')

      # The claim, stated directly: two tabs on the same board, one subscription between them.
      held = leader.evaluate(<<~JS)
        navigator.locks.query().then(
          (state) => state.held.filter((lock) => lock.name.startsWith('codaset.sync:')).length
        )
      JS
      assert_equal 1, held, 'both tabs held a lock, so neither is following the other'

      as_bob { move_card(Card.first, 'dev', 'doing') }

      # Everything the follower knows about this write arrived over BroadcastChannel from the
      # leader's socket — and it still fetched and morphed its own render, which is what keeps the
      # fragment per-viewer.
      follower.wait_for_selector('#dropzone-doing [data-card-id]')
      assert_empty follower.query_selector_all('#dropzone-todo [data-card-id]')
    end
  end

  test 'a card page follows its own card, and says so when it is deleted' do
    subject = card('Watch me', 'todo')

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

  test 'a tab that missed everything catches up on reconnect' do
    card('Before the drop', 'todo')

    sign_in(page, alice)
    visit board_path
    assert_selector '#dropzone-todo [data-card-id]', count: 1

    # Sever the socket, the way a laptop lid does. The tab keeps its DOM and its held head id.
    page.execute_script('window.__sync = document.querySelector("sync-stream")')
    page.execute_script(<<~JS)
      const consumer = globalThis[Symbol.for('codaset.sync.consumer')]
      window.__closed = true
      consumer.connection.webSocket.close()
    JS

    as_bob { move_card(Card.first, 'dev', 'done') }

    # No signal could have reached it. What brings it back is the `heads` transmit every connection
    # opens with: the ids differ from the ones it holds, which is an ordinary mismatch.
    assert_selector '#dropzone-done [data-card-id]', count: 1, wait: 15
  end
end
