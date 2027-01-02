# frozen_string_literal: true

require 'test_helper'

# The repo's first system tests. They exist for one thing the rest of the suite structurally cannot
# check: two people, two browsers, one board.
#
# Three settings here are load-bearing, and each of them costs hours when it is missing.
#
# **`CABLE_ADAPTER=async`.** `config/cable.yml` uses the `test` adapter, which exists to record
# broadcasts for `assert_broadcasts` and does **not** deliver them to real subscribers. With it, the
# page connects, subscribes, and then sits there while every assertion times out looking correct.
#
# **`use_transactional_tests = false`.** The Puma thread serving the browser has its own connection
# and cannot see the test's open transaction, so anything created in `setup` would be invisible to
# the page under test. Which means cleanup is ours — see `teardown`.
#
# **Four workers, not one per core.** Each has its own database, server, browsers and in-memory sync
# store, so they share nothing, but each also drives up to two browsers. On 18 cores four took the
# suite from 82s to 29s, and eight put it back to 79s. These tests are slow enough for workers to
# pay off well below Rails' threshold of 50, which half the suite, as CI runs it, falls under.
class ApplicationSystemTestCase < ActionDispatch::SystemTestCase
  # Must be set before the driver boots, and the server boots with the first test.
  ENV['CABLE_ADAPTER'] ||= 'async'

  driven_by :playwright, options: {
    browser_type: :chromium,
    headless: ENV['HEADFUL'].nil?,
    playwright_cli_executable_path: Rails.root.join('node_modules/.bin/playwright').to_s
  }

  self.use_transactional_tests = false

  parallelize(workers: 4, threshold: 8)

  teardown do
    # No transaction to roll back, so anything a test made has to go. Ordered by dependency rather
    # than relying on `dependent:`, because a half-cleaned database fails the *next* test, which is
    # the worst way to find out.
    #
    # Redis goes first for that same reason. It has no foreign keys to trip over, so clearing it
    # last meant one violation in the chain below aborted the block and carried lock and head
    # state into the next test on top of the half-cleaned database.
    Sync::Store.current.clear!

    Transition.delete_all
    Card.delete_all
    CardNumber.delete_all
    Dataset.delete_all
    ProjectWorkflow.delete_all
    Project.delete_all
    # Workflows hang off organisations, and projects and cards point into them, so they go after
    # both and before the organisations. A status can name the outcome it closes cards with, so
    # statuses go before outcomes.
    # Their rules point into statuses and memberships, so they go first of all.
    WorkflowEvent.delete_all
    RoleHolder.delete_all
    StatusRole.delete_all
    Role.delete_all
    AllowedMove.delete_all
    Status.delete_all
    Outcome.delete_all
    Stage.delete_all
    Workflow.delete_all
    OrganisationMembership.delete_all
    Organisation.delete_all
    Session.delete_all
    OneTimePasscode.delete_all
    User.delete_all
  end

  private

    # A second browser, for the other person. Capybara's own session, so it has its own cookie jar
    # and its own Action Cable connection — which is the entire point.
    #
    # Named, so it lives in Capybara's session pool. The pool is what `Capybara.reset_sessions!`
    # resets after every test, and Rails runs that *before* the `teardown` above deletes the data.
    # A bare `Capybara::Session.new` is never reset: its board stayed open into every later test,
    # kept refetching while the teardown was halfway through, and the server error it hit was
    # raised in whichever test happened to run next. Pooled, the browser is reused rather than
    # launched afresh each test, and a server error it causes fails the test that caused it.
    def second_session
      @second_session ||= Capybara.using_session(:second_browser) { |session| session }
    end

    # Types into a Components::MarkdownEditor, named by its textarea's id, as somebody would: a
    # click starts one that waits to be focused, and Markdown typed in it turns into formatting.
    def write_in(id, *keys, session: page)
      session.find("##{id}_editor").click
      session.find("##{id}_editor [contenteditable=true]").send_keys(*keys)
    end

    # What its form would post.
    def written_in(id, session: page) = session.find("##{id}", visible: :all).value

    # Cuts a page off, for a test that has installed the browser's clock.
    def drop_socket(browser)
      browser.evaluate(<<~JS)
        new Promise(resolve => {
          const socket = globalThis[Symbol.for('codaset.sync.consumer')].connection.webSocket
          socket.addEventListener('close', () => resolve(true), { once: true })
          socket.close()
        })
      JS
    end

    # Jumps past Action Cable's jittered poll and stale threshold, but not the five-minute
    # reconciliation.
    def reconnect_socket(browser) = browser.clock.fast_forward(30_000)

    # Signs a browser in without going through the mailer. The magic-link token is the app's own
    # passwordless path, so this exercises real authentication rather than stubbing it.
    def sign_in(session, user)
      otp = OneTimePasscode.create!(
        email_address: user.email_address,
        code_digest: BCrypt::Password.create(SecureRandom.hex),
        expires_at: 15.minutes.from_now,
        ip_address: '127.0.0.1',
        user_agent: 'system-test'
      )
      session.visit magic_session_path(token: otp.generate_token_for(:magic_link))
    end
end
