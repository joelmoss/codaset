# frozen_string_literal: true

require 'test_helper'

# The endpoints that call Card::Move, Card::Close, Card::Reopen and Card::Assign. What each command
# decides is tested with the command; this tests the wiring: parameters in, the right answer out —
# 204 or a 422 carrying the reason for the board, a redirect with a notice or an alert for a form.
class CardCommandsTest < ActionDispatch::IntegrationTest
  SYNC = { 'X-Sync-Request' => '1', 'Accept' => 'text/html' }.freeze

  setup do
    sign_in_as(users(:two))
    @project = Project.create!(name: 'Mag', organisation: organisations(:acme),
                               default_workflow: workflows(:acme_editorial))
    @card = Card.create!(title: 'Story', type: :feature, creator: users(:one), project: @project,
                         organisation: organisations(:acme), state: drafting.id)
  end

  def drafting = statuses(:editorial_drafting)
  def editing = statuses(:editorial_editing)

  test 'a board move answers 204 with no body and no head, and moves the card before its anchor' do
    anchor = Card.create!(title: 'Anchor', type: :feature, creator: users(:one), project: @project,
                          organisation: organisations(:acme), state: editing.id)

    patch move_card_path(@card), params: { status_id: editing.id, before_card_id: anchor.id },
                                 headers: SYNC

    assert_response :no_content
    assert_empty response.body
    # The client adopts a head only from a fragment it rendered — see docs/realtime-sync-plan.md.
    assert_nil response.headers['X-Sync-Heads']
    assert_nil flash[:notice], 'a 204 has no page to show a notice on'
    assert_equal [@card.id, anchor.id], Card.where(id: [@card, anchor]).in_board_order.pluck(:id)
    assert_equal editing, @card.reload.status
  end

  test 'a board move naming no status is refused, not an error' do
    patch move_card_path(@card), headers: SYNC

    assert_response :unprocessable_content
    assert_equal I18n.t('commands.refused.status_missing'), response.body
  end

  test 'a refused board move answers 422 with the reason, and writes nothing' do
    patch move_card_path(@card), params: { status_id: statuses(:editorial_scheduled).id },
                                 headers: SYNC

    assert_response :unprocessable_content
    assert_equal I18n.t('commands.refused.not_allowed', from: 'Drafting', to: 'Scheduled'),
                 response.body
    assert_equal drafting, @card.reload.status
  end

  test 'a move from a form says where the card went, or why it did not' do
    patch move_card_path(@card), params: { status_id: editing.id }

    assert_redirected_to card_path(@card)
    assert_equal I18n.t('flash.cards.moved', status: 'Editing'), flash[:notice]

    patch move_card_path(@card), params: { status_id: statuses(:editorial_published).id }

    assert_redirected_to card_path(@card)
    assert_equal I18n.t('commands.refused.not_allowed', from: 'Editing', to: 'Published'),
                 flash[:alert]
  end

  test 'closing and reopening say so' do
    patch close_card_path(@card), params: { outcome_id: outcomes(:editorial_spiked).id }

    assert_redirected_to card_path(@card)
    assert_equal I18n.t('flash.cards.closed', outcome: 'Spiked'), flash[:notice]
    assert_predicate @card.reload, :closed?

    patch reopen_card_path(@card)

    assert_equal I18n.t('flash.cards.reopened'), flash[:notice]
    assert_not_predicate @card.reload, :closed?
  end

  test 'an outcome of another workflow is refused with the reason' do
    patch close_card_path(@card), params: { outcome_id: outcomes(:acme_shipped).id }

    assert_equal I18n.t('commands.refused.outcome_unavailable'), flash[:alert]
    assert_not_predicate @card.reload, :closed?
  end

  test 'the card form assigns through the command' do
    patch card_path(@card), params: { card: { title: @card.title, assignee_id: users(:one).id } }
    assert_equal users(:one), @card.reload.assignee

    patch card_path(@card), params: { card: { title: @card.title, assignee_id: '' } }
    assert_nil @card.reload.assignee
  end

  test 'the card form refuses an assignee outside the organisation and writes nothing' do
    stranger = User.create!(email_address: 'stranger@example.com')

    patch card_path(@card), params: { card: { title: 'Renamed', assignee_id: stranger.id } }

    assert_response :unprocessable_content
    assert_nil @card.reload.assignee
    assert_equal 'Story', @card.title
  end

  # ADR 0003: nothing writes status or closure through a controller's update(params).
  test 'a generic update cannot move, close or reopen a card' do
    patch card_path(@card), params: { card: { title: 'Renamed', state: editing.id,
                                              outcome_id: outcomes(:editorial_spiked).id } }

    @card.reload
    assert_equal 'Renamed', @card.title
    assert_equal drafting, @card.status
    assert_not_predicate @card, :closed?
  end

  test 'the board renders on each card the moves its viewer may not make' do
    @card.update!(state: statuses(:editorial_legal_review).id)

    get cards_path(project_id: @project.id)

    reasons = JSON.parse(css_select('kanban-board').first['data-reasons'])
    refused = JSON.parse(css_select("#card-#{@card.id}").first['data-refused'])
    scheduled = refused.fetch(statuses(:editorial_scheduled).id)
    assert_equal I18n.t('commands.refused.role_required', roles: 'Legal', status: 'Scheduled'),
                 reasons[scheduled]
  end

  test 'a card the viewer cannot see is not found' do
    personal = Card.create!(title: 'Mine', type: :bug, creator: users(:two))
    sign_in_as(users(:one))

    patch move_card_path(personal), params: { status_id: editing.id }, headers: SYNC

    assert_response :not_found
  end
end
