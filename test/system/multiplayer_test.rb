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

  test 'membership changes refresh workflow permissions and revoke open detail pages' do
    card = create_card('Private discussion', 'Backlog')
    membership = @organisation.organisation_memberships.find_by!(user: bob)
    sign_in(page, bob)
    visit workflow_path(card.workflow)
    assert_selector '[data-read-only]'
    assert_selector 'sync-stream[data-sync-status="live"]'
    sign_in(second_session, bob)
    second_session.visit card_path(card)
    second_session.assert_selector 'sync-stream[data-sync-status="live"]'

    membership.update!(admin: true)
    assert_selector 'fieldset[data-editable]:not([disabled])'
    membership.destroy!
    assert_selector 'sync-stream[data-sync-status="gone"]'
    second_session.assert_selector 'sync-stream[data-sync-status="gone"]'
    second_session.assert_no_text card.title
  end

  # The dropzone of a status's column, which is keyed on the status id.
  def column(name) = "#dropzone-#{status(name).id} [data-card-id]"

  def create_card(title, status_name)
    Card.create!(title:, type: :feature, creator: alice, organisation: @organisation,
                 project: @project, state: status(status_name).id)
  end

  # A write attributed to Grace rather than to the test, so the signal carries a real actor.
  def as_bob(&)
    session = Session.create!(user: bob, user_agent: 'sys', ip_address: '127.0.0.1')
    Current.set(session:, &)
  end

  test 'organisation and project tabs follow activity order and assignment counts' do
    card = create_card('First draft', 'Backlog')
    create_card('Review', 'Backlog')
    sign_in(page, alice)
    visit organisation_path(@organisation, tab: 'created')
    sign_in(second_session, alice)
    second_session.visit organisation_project_path(@organisation, @project, tab: 'created')
    viewers = [page, second_session]
    first = 'main li[id^=card_]:first-child a'
    viewers.each { it.assert_selector first, text: 'Review' }

    assert_predicate Card::AddComment.call(card:, actor: bob, body: 'Update'), :ok?
    viewers.each { it.assert_selector first, text: card.title }
    assert_predicate Card::Assign.call(card:, actor: bob, assignee: alice), :ok?
    viewers.each { it.assert_selector 'nav[data-card-views] a', text: /Assigned to me\s*1/ }
  end

  test 'the first live result shows an avatar even for a login without words' do
    bob.update!(email_address: '_@example.com')
    sign_in(page, alice)
    visit root_path(tab: 'open', organisation_id: @organisation.id)
    assert_text 'No matching cards'
    assert_selector 'sync-stream[data-sync-status="live"]'

    Card.create!(title: 'First draft', type: :feature, creator: bob, assignee: bob,
                 organisation: @organisation)
    within('main li', text: 'First draft') do
      avatar = find("[title='#{bob.email_address}'] [aria-hidden=true]", text: '_')
      assert_operator avatar.evaluate_script('this.offsetWidth'), :>,
                      avatar.evaluate_script('this.nextElementSibling.offsetWidth')
    end
  end

  test 'the first project and assignee to arrive in a summary are styled' do
    studio = Organisation.create!(name: 'Studio', creator: alice)
    [alice, bob].each { OrganisationMembership.create!(user: it, organisation: studio) }
    sign_in(page, alice)
    visit organisation_path(studio, tab: 'assigned')
    assert_text 'No projects yet'
    assert_selector 'sync-stream[data-sync-status="live"]'

    project = Project.create!(name: 'Site', organisation: studio)
    Card.create!(title: 'First draft', type: :feature, creator: bob, assignee: bob, project:,
                 organisation: studio)
    within('#place-summary li', text: 'Site') do
      assert_text '1 open'
      assert_operator find('svg').evaluate_script('this.getBoundingClientRect().height'), :<, 20
      avatar = find("[title='#{bob.email_address}'] [aria-hidden=true]")
      assert_operator avatar.evaluate_script('this.offsetWidth'), :>,
                      avatar.evaluate_script('this.nextElementSibling.offsetWidth')
    end
  end

  test 'the list of organisations follows their cards' do
    sign_in(page, alice)
    visit organisations_path
    assert_selector 'main li', text: /Acme.*0 open/m
    assert_selector 'sync-stream[data-sync-status="live"]'

    create_card('First draft', 'Backlog')
    assert_selector 'main li', text: /Acme.*1 open/m
  end

  test 'the grouped list follows assignments, comments, organisation names and closure' do
    card = create_card('First draft', 'Backlog')
    other = create_card('Review', 'Backlog')
    other.update!(assignee: alice)
    sign_in(page, alice)
    visit root_path(group: 'project', organisation_id: @organisation.id, project_id: @project.id)
    assert_selector 'summary', text: 'Board · Acme (1)'
    assert_no_link card.title
    assert_selector 'sync-stream[data-sync-status="live"]'

    sign_in(second_session, bob)
    second_session.visit card_path(other)
    assert_predicate Card::Assign.call(card:, actor: bob, assignee: alice), :ok?
    assert_selector 'details li:first-child a', text: card.title
    assert_selector 'summary', text: 'Board · Acme (2)'
    find_field('Search all cards').send_keys('draft')

    page.execute_script(<<~JS)
      const consumer = globalThis[Symbol.for('codaset.sync.consumer')]
      consumer.connection.webSocket.addEventListener('message', ({ data }) => {
        const { message } = JSON.parse(data)
        if (message?.stream) window.signalKeys = Object.keys(message).sort()
      })
    JS
    write_in 'new_comment_body', 'Please take another look', session: second_session
    second_session.click_button 'Comment'
    assert_selector 'details li:first-child a', text: other.title
    assert_equal %w[head stream], page.evaluate_script('window.signalKeys')
    assert_field 'Search all cards', with: 'draft'

    @organisation.update!(name: 'Studio')
    assert_selector 'summary', text: 'Board · Studio (2)'
    outcome = card.workflow.outcomes.first
    assert_predicate Card::Close.call(card:, actor: bob, outcome:), :ok?
    assert_no_link card.title
    assert_selector 'summary', text: 'Board · Studio (1)'
    assert_selector 'nav[data-card-views] a', text: /Closed\s*1/
  end

  test 'a relocation leaves one search and enters another until the viewer loses access' do
    card = create_card('Print proofs', 'Backlog')
    create_card('Other work', 'Backlog')
    Card.create!(title: 'Print personal', type: :feature, creator: bob)
    filters = { layout: 'board', tab: 'closed', q: 'Print', organisation_id: @organisation.id }
    sign_in(page, alice)
    visit root_path(**filters, project_id: @project.id)
    sign_in(second_session, bob)
    second_session.visit root_path(**filters, project_id: 'none')
    assert_link card.title
    second_session.assert_text 'No matching cards'

    assert_predicate Card::Relocate.call(card:, actor: alice, project: nil), :ok?
    assert_text 'No matching cards'
    second_session.assert_selector 'section li', text: 'Print proofs'
    second_session.assert_no_selector :link, 'Print personal'
    second_session.assert_selector 'nav[data-card-views] a', text: /Closed\s*0/
    second_session.assert_selector :link, 'Clear filters',
                                   href: root_path(layout: 'board', tab: 'closed')
    second_session.assert_selector :field, 'Search all cards', with: 'Print'

    @organisation.organisation_memberships.find_by!(user: bob).destroy!
    second_session.assert_text 'No matching cards'
    second_session.assert_no_selector :link, card.title
    second_session.assert_no_selector "option[value='#{@organisation.id}']", visible: :all
  end

  test 'a collapsed project stays collapsed when activity moves it to the top' do
    card = create_card('Quiet work', 'Backlog')
    Card.create!(title: 'Newest', type: :feature, creator: alice)
    sign_in(page, alice)
    visit root_path(group: 'project', tab: 'open')
    find('summary', text: 'Board · Acme').send_keys(:enter)
    assert_no_link card.title

    assert_predicate Card::AddComment.call(card:, actor: bob, body: 'News'), :ok?
    assert_selector 'details:first-of-type summary', text: 'Board · Acme'
    assert_selector 'summary:focus', text: 'Board · Acme'
    assert_no_link card.title
    assert_link 'Newest'
  end

  test "a card moved in one browser appears in the other's, with no reload" do
    create_card('Shared work', 'Backlog')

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

  test 'a board of blocked cards follows a blocker in another project' do
    elsewhere = Project.create!(name: 'Elsewhere', organisation: @organisation,
                                default_workflow: @project.default_workflow)
    blocked = create_card('Booking form', 'Backlog')
    blocker = Card.create!(title: 'Date picker', type: :feature, creator: alice,
                           organisation: @organisation, project: elsewhere)
    sign_in(page, alice)
    visit cards_path(project_id: @project.id, blocked: 'yes')
    assert_selector 'sync-stream[data-sync-status="live"]'
    assert_no_link 'Booking form'

    as_bob { Card::AddBlocker.call(card: blocked, actor: bob, blocker:) }
    assert_link 'Booking form'
    outcome = blocker.workflow.outcomes.first
    as_bob { Card::Close.call(card: blocker.reload, actor: bob, outcome:) }
    assert_no_link 'Booking form'
    as_bob { Card::Reopen.call(card: blocker.reload, actor: bob) }
    assert_link 'Booking form'
    as_bob { Card::RemoveBlocker.call(card: blocked.reload, actor: bob, blocker:) }
    assert_no_link 'Booking form'
  end

  test 'both cards in a dependency follow it, and the blocked one follows its blocker' do
    blocked = create_card('Booking form', 'Backlog')
    blocker = create_card('Date picker', 'Backlog')
    sign_in(page, alice)
    visit card_path(blocked)
    sign_in(second_session, bob)
    second_session.visit card_path(blocker)
    [page, second_session].each { it.assert_selector 'sync-stream[data-sync-status="live"]' }

    as_bob { Card::AddBlocker.call(card: blocked, actor: bob, blocker:) }
    badge = I18n.t('cards.dependencies.blocked.one')
    assert_text badge
    second_session.assert_selector '#dependencies li', text: 'Booking form'

    as_bob { Card::Edit.call(card: blocker, actor: bob, title: 'Calendar') }
    assert_selector '#dependencies li', text: 'Calendar'
    outcome = blocker.workflow.outcomes.first
    as_bob { Card::Close.call(card: blocker.reload, actor: bob, outcome:) }
    assert_no_text badge
    as_bob { Card::Reopen.call(card: blocker.reload, actor: bob) }
    assert_text badge
    as_bob do
      Card::Destroy.call(card: blocker.reload, actor: bob,
                         title_digest: Card::Destroy.title_digest(blocker),
                         unblocked_digest: Card::Destroy.unblocked_digest(blocker))
    end
    assert_no_text badge
    assert_no_selector '#dependencies'
    assert_no_link 'Blocked by', href: '#blocked_by-list'
  end

  test 'both cards show a related link as it is added and removed' do
    one = create_card('Booking form', 'Backlog')
    other = create_card('Date picker', 'Backlog')
    sign_in(page, alice)
    visit card_path(one)
    sign_in(second_session, bob)
    second_session.visit card_path(other)
    [page, second_session].each { it.assert_selector 'sync-stream[data-sync-status="live"]' }

    as_bob { Card::AddRelated.call(card: one, actor: bob, related: other) }
    assert_selector '#related li', text: 'Date picker'
    second_session.assert_selector '#related li', text: 'Booking form'
    as_bob { Card::RemoveRelated.call(card: other.reload, actor: bob, related: one.reload) }
    [page, second_session].each { it.assert_no_selector '#related li' }
  end

  test 'cards enter and leave a board that hides children as they gain and lose a parent' do
    parent = create_card('Improve booking', 'Backlog')
    child = create_card('Booking form', 'Backlog')
    sign_in(page, alice)
    visit board_path
    find('#board-filters > summary').click
    click_on I18n.t('cards.child_filter.hide')
    assert_selector '#board-filters > summary', text: 'Filters (1)'
    assert_selector 'sync-stream[data-sync-status="live"]'
    assert_link 'Booking form'

    as_bob { Card::SetParent.call(card: child, actor: bob, parent:) }
    assert_no_link 'Booking form'
    assert_text I18n.t('cards.filters.hidden.one')
    find('#board-filters > summary').click
    click_on I18n.t('cards.child_filter.show')
    assert_selector '[data-parent-link]', text: 'Improve booking'
    assert_selector 'sync-stream[data-sync-status="live"]'

    as_bob { Card::Edit.call(card: parent, actor: bob, title: 'Improve checkout') }
    assert_selector '[data-parent-link]', text: 'Improve checkout'
    as_bob { Card::SetParent.call(card: child.reload, actor: bob, parent: nil) }
    assert_no_selector '[data-parent-link]'
  end

  test 'a second tab in the same browser follows the first instead of subscribing itself' do
    create_card('Shared work', 'Backlog')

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
    subject = create_card('Watch me', 'Backlog')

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
    watched = create_card('Waiting its turn', 'Backlog')
    occupant = create_card('In the way', 'In progress')
    full = "button[name='status_id'][value='#{status('In progress').id}']"

    sign_in(page, alice)
    visit card_path(watched)
    assert_selector 'sync-stream[data-sync-status="live"]'
    assert_selector "#{full}[disabled]", visible: :all

    sign_in(second_session, bob)
    second_session.visit card_path(occupant)
    second_session.find('#card-panel-actions summary').click
    second_session.click_on 'Ready'
    second_session.assert_selector '#card-panel-actions summary', text: 'Ready'

    assert_selector "#{full}:not([disabled])", visible: :all
    assert_equal 'Ready', occupant.reload.status.name
  end

  # A deploy, as an open page meets it: the next update is rendered by another release.
  test 'a page open across a deploy reloads itself, but not over a comment being written' do
    release = Components::Sync::Stream.release
    deploy = ->(name) { Components::Sync::Stream.instance_variable_set(:@release, name) }
    card = create_card('Before', 'Backlog')
    sign_in(page, alice)
    visit card_path(card)
    assert_selector 'sync-stream[data-sync-status="live"]'
    # Heard live once, so the socket is known to be open.
    as_bob { card.update!(title: 'Connected') }
    assert_selector 'h1', text: 'Connected'
    page.execute_script('window.opened = true')

    deploy.call('second')
    as_bob { card.update!(title: 'After') }
    assert_selector 'sync-stream[release=second][data-sync-status=live]'
    assert_selector 'h1', text: 'After'
    assert_nil page.evaluate_script('window.opened')

    write_in 'new_comment_body', 'Half a comment'
    deploy.call('third')
    as_bob { card.update!(title: 'Later') }
    assert_text 'Codaset has been updated.'
    assert_selector 'h1', text: 'After'
    assert_equal 'Half a comment', written_in('new_comment_body')

    click_button 'Reload'
    assert_selector 'h1', text: 'Later'
    assert_no_text 'Codaset has been updated.'
  ensure
    deploy.call(release)
  end

  test 'a board reloaded after a deploy stays on its project, whatever another tab opened' do
    release = Components::Sync::Stream.release
    other = Project.create!(name: 'Other', organisation: @organisation)
    card = create_card('Before', 'Backlog')
    sign_in(page, alice)
    visit board_path
    visit cards_path
    assert_selector 'sync-stream[data-sync-status="live"]'
    as_bob { card.update!(title: 'Connected') }
    assert_selector column('Backlog'), text: 'Connected'
    page.evaluate_async_script('fetch(arguments[0]).then(it => arguments[1](it.status))',
                               cards_path(project_id: other.id))

    Components::Sync::Stream.instance_variable_set(:@release, 'second')
    as_bob { card.update!(title: 'After') }

    assert_selector 'sync-stream[release=second]'
    assert_selector column('Backlog'), text: 'After'
  ensure
    Components::Sync::Stream.instance_variable_set(:@release, release)
  end

  test 'a tab that missed everything catches up on reconnect' do
    card = create_card('Before the drop', 'Backlog')
    sign_in(page, alice)

    page.driver.with_playwright_page do |browser|
      browser.clock.install
      visit board_path

      # The initial HTML can be visible before the socket opens. Observe a live change first.
      as_bob { card.update!(title: 'Connected') }
      assert_selector column('Backlog'), text: 'Connected'

      drop_socket(browser)
      as_bob { card.update!(state: status('Done').id) }
      assert_selector column('Backlog'), text: 'Connected'

      # Only the new subscription's heads can reveal the missed move.
      reconnect_socket(browser)
      assert_selector column('Done'), text: 'Connected', count: 1
      assert_no_selector column('Backlog')
    end
  end
end
