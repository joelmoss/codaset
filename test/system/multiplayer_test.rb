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
  end

  def alice = @alice ||= User.create!(email_address: 'ada.lovelace@example.com')
  def bob = @bob ||= User.create!(email_address: 'grace.hopper@example.com')

  def card(title, state)
    Card.create!(title:, type: :feature, creator: alice, organisation: @organisation)
        .tap { it.transition_to!(state) }
  end

  test "a card moved in one browser appears in the other's, with no reload" do
    card('Shared work', 'dev:todo')

    sign_in(page, alice)
    visit cards_path
    assert_selector 'sync-stream[data-sync-status="live"]'
    assert_selector '#dropzone-dev_todo [data-card-id]', count: 1

    sign_in(second_session, bob)
    second_session.visit cards_path
    second_session.assert_selector '#dropzone-dev_todo [data-card-id]', count: 1

    # Bob moves it. Not through a synthetic drag — through the app's own PATCH path, which is what
    # a drop actually does.
    moved = Card.first
    Current.set(session: Session.create!(user: bob, user_agent: 'sys', ip_address: '127.0.0.1')) do
      moved.update!(state: 'dev:doing')
    end

    # Alice's page has to notice on its own. No reload, no refresh, no polling loop of ours.
    assert_selector '#dropzone-dev_doing [data-card-id]', count: 1
    assert_selector '#dropzone-dev_todo [data-card-id]', count: 0
    assert_selector '#count-dev_doing', text: '1'
  end

  test 'a second tab in the same browser follows the first instead of subscribing itself' do
    card('Shared work', 'dev:todo')

    sign_in(page, alice)
    visit cards_path
    assert_selector 'sync-stream[data-sync-status="live"]'
    assert_selector '#dropzone-dev_todo [data-card-id]', count: 1

    page.driver.with_playwright_page do |leader|
      # A second *page*, not a second session. Same browser context means one cookie jar, one Web
      # Locks manager and one BroadcastChannel bus — which is the whole mechanism. The two Capybara
      # sessions the other tests use are two separate contexts, so leader election never runs
      # between them and this path has no other way to be reached.
      follower = leader.context.new_page
      follower.goto(leader.url)
      follower.wait_for_selector('#dropzone-dev_todo [data-card-id]')

      # The claim, stated directly: two tabs on the same board, one subscription between them.
      held = leader.evaluate(<<~JS)
        navigator.locks.query().then(
          (state) => state.held.filter((lock) => lock.name.startsWith('codaset.sync:')).length
        )
      JS
      assert_equal 1, held, 'both tabs held a lock, so neither is following the other'

      Current.set(session: Session.create!(user: bob, user_agent: 'sys',
                                           ip_address: '127.0.0.1')) do
        Card.first.update!(state: 'dev:doing')
      end

      # Everything the follower knows about this write arrived over BroadcastChannel from the
      # leader's socket — and it still fetched and morphed its own render, which is what keeps the
      # fragment per-viewer.
      follower.wait_for_selector('#dropzone-dev_doing [data-card-id]')
      assert_empty follower.query_selector_all('#dropzone-dev_todo [data-card-id]')
    end
  end

  test 'each browser sees the other in the avatar stack' do
    card('Shared work', 'dev:todo')

    sign_in(page, alice)
    visit cards_path
    assert_selector 'sync-presence [data-user-id]', count: 1

    sign_in(second_session, bob)
    second_session.visit cards_path

    # Alice's stack grows without her doing anything. This is the one fragment broadcast as HTML,
    # so it is also the only place the off-request render is exercised end to end.
    assert_selector 'sync-presence [data-user-id]', count: 2
    assert_selector "sync-presence [data-user-id='#{bob.id}']"
    assert_selector "sync-presence [data-user-id='#{alice.id}'][data-self]"
  end

  test 'a second tab shows the roster without opening a connection of its own' do
    card('Shared work', 'dev:todo')

    sign_in(page, alice)
    visit cards_path
    assert_selector 'sync-presence [data-user-id]', count: 1

    page.driver.with_playwright_page do |leader|
      follower = leader.context.new_page
      follower.goto(leader.url)

      # The roster reaches it over BroadcastChannel, replayed by the leader — this tab holds no
      # presence subscription, so nothing on the wire would ever have told it otherwise. Without
      # the replay a quiet room leaves a new tab blank indefinitely.
      follower.wait_for_selector("sync-presence [data-user-id='#{alice.id}']")

      # Two elections, both settled in this browser: the board channel and the presence room.
      held = leader.evaluate(<<~JS)
        navigator.locks.query().then((state) =>
          state.held.filter((lock) => lock.name.startsWith('codaset.')).length
        )
      JS
      assert_equal 2, held, 'presence and the board should hold one lock each, no more'

      # And the roster still says one person, not two: a browser is one presence, however many
      # tabs it has open.
      assert_equal 1, follower.query_selector_all('sync-presence [data-user-id]').size
    end
  end

  test 'a card page follows its own card, and says so when it is deleted' do
    subject = card('Watch me', 'dev:todo')

    sign_in(page, alice)
    visit card_path(subject)
    assert_selector 'sync-stream[data-sync-status="live"]'
    assert_selector 'h1', text: 'Watch me'

    Current.set(session: Session.create!(user: bob, user_agent: 'sys', ip_address: '127.0.0.1')) do
      subject.update!(title: 'Renamed by Grace')
    end
    assert_selector 'h1', text: 'Renamed by Grace'

    subject.destroy!

    # Terminal, and specifically not "offline" — retrying a 404 forever while telling someone their
    # network is down is the wrong story twice.
    assert_selector 'sync-stream[data-sync-status="gone"]'
    assert_selector '#sync-status-gone', visible: true
  end

  test 'a tab that missed everything catches up on reconnect' do
    card('Before the drop', 'dev:todo')

    sign_in(page, alice)
    visit cards_path
    assert_selector '#dropzone-dev_todo [data-card-id]', count: 1

    # Sever the socket, the way a laptop lid does. The tab keeps its DOM and its held head id.
    page.execute_script('window.__sync = document.querySelector("sync-stream")')
    page.execute_script(<<~JS)
      const consumer = globalThis[Symbol.for('codaset.sync.consumer')]
      window.__closed = true
      consumer.connection.webSocket.close()
    JS

    Current.set(session: Session.create!(user: bob, user_agent: 'sys', ip_address: '127.0.0.1')) do
      Card.first.update!(state: 'dev:done')
    end

    # No signal could have reached it. What brings it back is the `heads` transmit every connection
    # opens with: the ids differ from the ones it holds, which is an ordinary mismatch.
    assert_selector '#dropzone-dev_done [data-card-id]', count: 1, wait: 15
  end
end
