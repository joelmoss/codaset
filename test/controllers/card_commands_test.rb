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

  # What the undo bar in the last response would post back.
  def rendered_undo_fields
    css_select('card-undo input[name^="undo["]').to_h do |input|
      [input['name'][/undo\[(\w+)\]/, 1], input['value']]
    end
  end

  test 'a board move answers its undo bar, and moves the card before its anchor' do
    anchor = Card.create!(title: 'Anchor', type: :feature, creator: users(:one), project: @project,
                          organisation: organisations(:acme), state: editing.id)

    patch move_card_path(@card), params: { status_id: editing.id, before_card_id: anchor.id },
                                 headers: SYNC

    assert_response :success
    # The client adopts a head only from a fragment it rendered (see sequencer.test.js).
    assert_nil response.headers['X-Sync-Heads']
    assert_nil flash[:undo], 'the bar is the response, not a flash for a page nobody loads'
    assert_select 'card-undo[data-remote] p', text: I18n.t('flash.cards.moved', status: 'Editing')
    assert_match(/\A<card-undo/, response.body, 'the bar alone, with no layout around it')
    assert_equal [@card.id, anchor.id], Card.where(id: [@card, anchor]).in_board_order.pluck(:id)
    assert_equal editing, @card.reload.status
  end

  test 'a board reorder answers 204 with no body: there is no move to undo' do
    other = Card.create!(title: 'Other', type: :feature, creator: users(:one), project: @project,
                         organisation: organisations(:acme), state: drafting.id)

    patch move_card_path(@card), params: { status_id: drafting.id, after_card_id: other.id },
                                 headers: SYNC

    assert_response :no_content
    assert_empty response.body
  end

  test 'the undo bar a board move answers moves the card back, answering 204' do
    patch move_card_path(@card), params: { status_id: editing.id }, headers: SYNC

    patch undo_card_path(@card), params: { undo: rendered_undo_fields }, headers: SYNC

    assert_response :no_content
    assert_equal drafting, @card.reload.status
  end

  test 'the undo bar of a drop that closed the card reopens it and moves it back' do
    editing.update!(closes_with_outcome: outcomes(:editorial_spiked))
    patch move_card_path(@card), params: { status_id: editing.id }, headers: SYNC
    assert_predicate @card.reload, :closed?

    patch undo_card_path(@card), params: { undo: rendered_undo_fields }, headers: SYNC

    assert_response :no_content
    assert_not_predicate @card.reload, :closed?
    assert_equal drafting, @card.status
  end

  test 'an undo from a board that the rules now refuse answers 422 with the reason' do
    patch move_card_path(@card), params: { status_id: editing.id }, headers: SYNC
    AllowedMove.where(workflow: workflows(:acme_editorial), from_status: editing,
                      to_status: drafting).delete_all

    patch undo_card_path(@card), params: { undo: rendered_undo_fields }, headers: SYNC

    assert_response :unprocessable_content
    assert_equal I18n.t('commands.refused.not_allowed', from: 'Editing', to: 'Drafting'),
                 response.body
  end

  test 'every board page loads the undo bar its drops will answer with' do
    get cards_path(project_id: @project.id)

    assert_response :success
    assert_select 'card-undo', count: 0
    assert_match %r{card/undo_bar/ns\.module\.css}, response.body

    get cards_path(workflow_id: workflows(:acme_editorial).id, across: 'organisation')

    assert_response :success
    assert_match %r{card/undo_bar/ns\.module\.css}, response.body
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
    assert_equal I18n.t('flash.cards.moved', status: 'Editing'), flash[:undo]['message']

    patch move_card_path(@card), params: { status_id: statuses(:editorial_published).id }

    assert_redirected_to card_path(@card)
    assert_equal I18n.t('commands.refused.not_allowed', from: 'Editing', to: 'Published'),
                 flash[:alert]
  end

  test 'closing and reopening say so' do
    patch close_card_path(@card), params: { outcome_id: outcomes(:editorial_spiked).id }

    assert_redirected_to card_path(@card)
    assert_equal I18n.t('flash.cards.closed', outcome: 'Spiked'), flash[:undo]['message']
    assert_predicate @card.reload, :closed?

    patch reopen_card_path(@card)

    assert_equal I18n.t('flash.cards.reopened'), flash[:undo]['message']
    assert_not_predicate @card.reload, :closed?
  end

  # --- Undo -------------------------------------------------------------------------------------

  test 'a move from a form offers its undo, which moves the card back' do
    patch move_card_path(@card), params: { status_id: editing.id }
    undo = flash[:undo]
    assert_equal({ 'action' => 'move', 'status_id' => drafting.id,
                   'seq' => @card.reload.history_seq, 'reopen' => false },
                 undo.except('message'))

    patch undo_card_path(@card), params: { undo: undo.except('message') }

    assert_redirected_to card_path(@card)
    assert_equal I18n.t('flash.cards.undone'), flash[:notice]
    assert_equal drafting, @card.reload.status
  end

  # The undo is the move's own, answered by the command: somebody moving the card between the
  # move's commit and the response being built must not have their move offered back as ours.
  test 'a move offers the undo its command answered, not one read after it' do
    legal = statuses(:editorial_legal_review)
    teammate = users(:one)
    move = Card::Move.method(:call)
    Card::Move.define_singleton_method(:call) do |**args|
      move.call(**args).tap do
        teammates = move.call(card: Card.find(args[:card].id), to: legal, actor: teammate)
        raise 'the teammate could not move it' if teammates.refused?
      end
    end
    begin
      patch move_card_path(@card), params: { status_id: editing.id }
    ensure
      Card::Move.singleton_class.remove_method(:call)
    end

    patch undo_card_path(@card), params: { undo: flash[:undo].except('message') }

    assert_equal I18n.t('commands.refused.undo_stale'), flash[:alert]
    assert_equal legal, @card.reload.status
  end

  test 'the rendered undo of a move that closed the card reopens it and moves it back' do
    editing.update!(closes_with_outcome: outcomes(:editorial_spiked))
    patch move_card_path(@card), params: { status_id: editing.id }
    follow_redirect!
    assert_predicate @card.reload, :closed?

    fields = css_select('card-undo input[name^="undo["]').to_h do |input|
      [input['name'][/undo\[(\w+)\]/, 1], input['value']]
    end
    patch undo_card_path(@card), params: { undo: fields }

    assert_not_predicate @card.reload, :closed?
    assert_equal drafting, @card.status
  end

  test 'the undo of a reopen closes the card with the outcome it had' do
    Card::Close.call(card: @card, outcome: outcomes(:editorial_spiked), actor: users(:two))

    patch reopen_card_path(@card)
    patch undo_card_path(@card), params: { undo: flash[:undo].except('message') }

    assert_equal outcomes(:editorial_spiked), @card.reload.outcome
  end

  test 'an undo the rules now refuse says why' do
    patch move_card_path(@card), params: { status_id: editing.id }
    undo = flash[:undo].except('message')
    AllowedMove.where(workflow: workflows(:acme_editorial), from_status: editing,
                      to_status: drafting).delete_all

    patch undo_card_path(@card), params: { undo: }

    assert_equal I18n.t('commands.refused.not_allowed', from: 'Editing', to: 'Drafting'),
                 flash[:alert]
    assert_equal editing, @card.reload.status
  end

  test 'the card page renders the undo outside the synced region, and a refetch leaves it out' do
    patch move_card_path(@card), params: { status_id: editing.id }
    follow_redirect!

    assert_select 'main > card-undo button', text: I18n.t('cards.panel.undo')
    assert_select 'sync-stream card-undo', count: 0

    get card_path(@card, sync_fragment: 1)
    assert_select 'card-undo', count: 0
  end

  test 'the timeline shows closing, reopening and their undos with who, newest first' do
    patch close_card_path(@card), params: { outcome_id: outcomes(:editorial_spiked).id }
    patch undo_card_path(@card), params: { undo: flash[:undo].except('message') }
    sign_in_as(users(:one))
    patch reopen_card_path(@card) # refused: already open
    patch close_card_path(@card), params: { outcome_id: outcomes(:editorial_spiked).id }
    patch reopen_card_path(@card)
    patch undo_card_path(@card), params: { undo: flash[:undo].except('message') }

    get card_path(@card)

    rows = css_select('[data-timeline-entry]').map do |row|
      [row.at_css('[data-timeline-verb]').text.squish, row.at_css('[data-timeline-actor]').text]
    end
    closed = "#{I18n.t('cards.timeline.close')} Spiked"
    assert_equal [
      ["#{I18n.t('cards.timeline.close_undo')} Spiked", users(:one).email_address],
      [I18n.t('cards.timeline.reopen'), users(:one).email_address],
      [closed, users(:one).email_address],
      [I18n.t('cards.timeline.reopen_undo'), users(:two).email_address],
      [closed, users(:two).email_address],
      ["#{I18n.t('cards.timeline.created')} Drafting", users(:two).email_address]
    ], rows
  end

  test 'a move that closed the card on arrival reads as both, the close after the move' do
    editing.update!(closes_with_outcome: outcomes(:editorial_spiked))

    patch move_card_path(@card), params: { status_id: editing.id }
    get card_path(@card)

    closed = "#{I18n.t('cards.timeline.close')} Spiked #{I18n.t('cards.timeline.on_arrival')}"
    assert_equal([closed, "#{I18n.t('cards.timeline.moved')} Editing",
                  "#{I18n.t('cards.timeline.created')} Drafting"],
                 css_select('[data-timeline-verb]').map { it.text.squish })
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
