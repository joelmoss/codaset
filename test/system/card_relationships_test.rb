# frozen_string_literal: true

require 'application_system_test_case'
require 'test_helpers/api_test_helper'

# Three children in three projects, one blocking another, worked through end to end: two people
# watch in two browsers while an agent works through the API. Each rule (WORKFLOW.md) is tested
# where it lives. This is the proof that they hold together.
class CardRelationshipsTest < ApplicationSystemTestCase
  include ApiTestHelper

  setup do
    @other = users(:two)
    configure('PRIVATE_ACCESS_EMAILS' => [@operator, @other].map(&:email_address).join(','))
    @organisation = Organisation.create!(name: 'Bookings', creator: @operator)
    [@operator, @other].each { @organisation.organisation_memberships.create!(user: it) }

    @parent = create_card('Improve booking', 'London')
    @form = create_card('Build the booking form', 'London', parent: @parent)
    @api = create_card('Add availability to the API', 'Platform', parent: @parent)
    @picker = create_card('Update the date picker', 'Hue', parent: @parent)
    act(Card::AddBlocker, @form, blocker: @api)
    act(Card::AddRelated, @picker, related: create_card('Date picker traps focus', 'Hue'))
  end

  teardown { ApiCredential.delete_all }

  def create_card(title, project, parent: nil)
    project = @organisation.projects.find_or_create_by!(name: project)
    Card.create!(title:, type: :feature, creator: @operator, organisation: @organisation, project:)
        .tap { |card| act(Card::SetParent, card, parent:) if parent }
  end

  def act(command, card, **)
    result = command.call(card: Card.find(card.id), actor: @other, **)
    assert_predicate result, :ok?
    result
  end

  def status(name) = @form.workflow.statuses.find_by!(name:)
  def shipped = @form.workflow.outcomes.first
  def progress(closed) = I18n.t('cards.children.progress', closed:, total: 3)
  def blocked = I18n.t('cards.dependencies.blocked.one')

  # An agent client, on a connection of its own.
  def agent(path, **body)
    url = URI.join(page.current_url, "/api/v1/cards/#{path}")
    request = Net::HTTP::Post.new(url, headers.merge('Content-Type' => 'application/json',
                                                     'Idempotency-Key' => SecureRandom.uuid))
    request.body = { dataset_id: @dataset.id, **body }.to_json
    response = Net::HTTP.start(url.host, url.port) { it.request(request) }
    [response.code.to_i, JSON.parse(response.body)]
  end

  def eligible
    [{ workflow_id: @form.workflow.id, status_ids: [@form.status.id],
       start_status_id: status('In progress').id }]
  end

  def next_child = agent("#{@parent.id}/next-child", eligible:).last.dig('data', 'id')
  def claim(child) = agent("#{@parent.id}/next-child/claim", child_id: child.id, eligible:)

  def start(card)
    agent("#{card.id}/move", verb: 'move', status_id: status('In progress').id,
                             expected_history_seq: card.reload.history_seq)
  end

  def on_board(card) = "[data-card-id='#{card.id}']"

  # Set on the page itself, so it is gone if the page is ever loaded again.
  def watch(session, user, path)
    sign_in(session, user)
    session.visit path
    session.assert_selector 'sync-stream[data-sync-status="live"]'
    session.execute_script('window.neverReloaded = true')
  end

  def assert_never_reloaded(session)
    assert session.evaluate_script('window.neverReloaded === true')
  end

  test 'a parent is worked through while two people watch, and only the parent closes' do
    watch(page, @operator, card_path(@parent))
    watch(second_session, @other, card_path(@form))
    assert_text progress(0)
    second_session.assert_text blocked

    # The form is blocked, so the API card is next, and only one client gets it.
    assert_equal @api.id, next_child
    assert_equal 200, claim(@api).first
    assert_equal([409, 'next_child_changed'],
                 claim(@api).then { |code, body| [code, body.dig('error', 'code')] })
    assert_equal 200, start(@api).first
    assert_selector '#children li', text: /#{@api.title}.*in progress/mi

    code, body = start(@form)
    assert_equal [422, 'confirmation_needed'], [code, body.dig('error', 'code')]
    assert_equal card_confirmation_path(@form), URI(body.dig('error', 'review_url')).path

    # Done is not closed.
    act(Card::Move, @api, to: status('Done'))
    assert_selector '#children li', text: /#{@api.title}.*done/mi
    assert_text progress(0)
    second_session.assert_text blocked

    act(Card::Close, @api, outcome: shipped)
    assert_text progress(1)
    second_session.assert_no_text blocked
    assert_equal @form.id, next_child
    assert_equal [200, 200], [claim(@form).first, start(@form).first]
    second_session.assert_text(/in progress/i)

    act(Card::Reopen, @api)
    assert_text progress(0)
    second_session.assert_text blocked
    assert_equal status('In progress'), @form.reload.status
    [page, second_session].each { assert_never_reloaded(it) }

    2.times do |attempt|
      find('#card-panel-actions summary').click
      click_on shipped.name
      assert_text I18n.t('cards.confirmation.open_children.other', count: 3)
      [@form, @api, @picker].each { assert_link it.title }
      click_on I18n.t(attempt.zero? ? 'cancel' : 'close', scope: 'cards.confirmation')
      assert_selector '#children'
      assert_equal attempt.positive?, @parent.reload.closed?
      # A page loaded afresh agrees with the one that was updated live.
      assert_text progress(0)
      assert_selector '#children li', count: 3
    end
    assert(@parent.children.none?(&:closed?))
    assert_never_reloaded(second_session)
    second_session.refresh
    second_session.assert_text blocked
  end

  test 'a child row follows a blocker outside the family without losing the filter or draft' do
    blocker = create_card('Approve dates', 'Approvals')
    watch(page, @operator, card_path(@parent))
    check 'Open only'
    write_in 'new_comment_body', 'Please check the dates'
    badge = "#child-#{@picker.id} [data-blocked]"

    act(Card::AddBlocker, @picker, blocker:)
    assert_selector badge, text: 'Blocked by 1'
    act(Card::Close, blocker, outcome: shipped)
    assert_no_selector badge
    act(Card::Reopen, blocker)
    assert_selector badge
    act(Card::RemoveBlocker, @picker, blocker:)
    assert_no_selector badge
    assert_checked_field 'Open only'
    assert_selector '#new_comment [contenteditable=true]', text: 'Please check the dates'
    assert_never_reloaded(page)
  end

  test 'a filtered board that was disconnected catches up when it reconnects' do
    sign_in(page, @operator)
    page.driver.with_playwright_page do |browser|
      browser.clock.install
      visit cards_path(project_id: @form.project_id, blocked: 'yes')
      # The page can show before its socket opens, so see one live change first.
      act(Card::Edit, @form, title: 'Booking form')
      assert_selector on_board(@form), text: 'Booking form'

      drop_socket(browser)
      act(Card::Close, @api, outcome: shipped)
      act(Card::AddBlocker, @parent, blocker: @picker)
      assert_selector on_board(@form)
      assert_no_selector on_board(@parent)

      reconnect_socket(browser)
      assert_selector on_board(@parent)
      assert_no_selector on_board(@form)
    end
  end
end
