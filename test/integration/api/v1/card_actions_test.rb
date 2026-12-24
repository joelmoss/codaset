# frozen_string_literal: true

require 'test_helper'
require 'test_helpers/api_test_helper'
require 'test_helpers/lock_test_helper'

class ApiCardActionsTest < ActionDispatch::IntegrationTest
  include ApiTestHelper
  include LockTestHelper

  setup do
    @card = Card.create!(organisation: organisations(:acme), creator: @operator, type: :bug,
                         title: 'Plan', state: statuses(:acme_plan_todo).id)
    @path = "/api/v1/cards/#{@card.id}"
    @doing = statuses(:acme_plan_doing)
  end

  test 'a move rechecks the advertised destination and returns the actual refusal' do
    body = { verb: 'move', status_id: @doing.id, expected_history_seq: 0 }
    preview = act('move', **body, dry_run: true)
    assert_equal @doing.id, preview.dig('data', 'status_id')
    assert_nil preview['undo_token']
    @doing.update!(requires_assignee: true)
    error = act('move', **body, expect: :unprocessable_content).fetch('error')
    assert_equal 'assignee_required', error['code']
    get(@path, headers:)
    assert_api_response :ok
    action = response.parsed_body.dig('data', 'actions').find do |item|
      item['status_id'] == @doing.id && item['verb'] == 'move'
    end
    assert_equal action['refusal'], error.except('retryable')
  end

  test 'advance, pause and resume use the live actions and require the observed history' do
    act('move', verb: 'advance', expect: :unprocessable_content)
    advanced = act('move', verb: 'advance', expected_history_seq: 0.0)
    assert_equal @doing.id, advanced.dig('data', 'status_id')
    stale = act('move', verb: 'pause', expected_history_seq: 0, expect: :conflict)
    assert_equal 'stale_history', stale.dig('error', 'code')
    paused = act('move', verb: 'pause', expected_history_seq: 1)
    assert_equal statuses(:acme_on_hold).id, paused.dig('data', 'status_id')
    resumed = act('move', verb: 'resume', expected_history_seq: 2)
    assert_equal @doing.id, resumed.dig('data', 'status_id')
  end

  test 'a parent with open children is closed only on the page the refusal links to' do
    child = Card.create!(organisation: organisations(:acme), creator: @operator, type: :bug,
                         title: 'Still open')
    Card::SetParent.call(card: child, actor: @operator, parent: @card)
    body = { outcome_id: outcomes(:acme_shipped).id, expected_history_seq: 0 }

    [{ dry_run: true }, {}].each do |options|
      error = act('close', **body, **options, expect: :unprocessable_content).fetch('error')
      assert_equal 'confirmation_needed', error['code']
      assert_equal([[child.id, 'Still open', card_url(child)]],
                   error['cards'].map { it.values_at('id', 'title', 'url') })
      assert_equal card_confirmation_url(@card, perform: 'close', outcome_id: body[:outcome_id]),
                   error['review_url']
    end
    assert_not @card.reload.closed?
    comment = act('close', **body, comment: 'Done', expect: :unprocessable_content)
    assert_includes comment.dig('error', 'message'),
                    I18n.t('commands.refused.comment_not_saved')
    act('close', **body, confirmed: 'x', expect: :unprocessable_content)
    assert_not @card.reload.closed?
  end

  test 'a blocked card is started only on the page, even after an allowed preview' do
    body = { verb: 'advance', expected_history_seq: 0 }
    act('move', **body, dry_run: true)
    blocker = Card.create!(organisation: organisations(:acme), creator: @operator, type: :bug,
                           title: 'First')
    Card::AddBlocker.call(card: @card, actor: @operator, blocker:)

    error = act('move', **body, expect: :unprocessable_content).fetch('error')
    assert_equal ['confirmation_needed', [[blocker.id, 'open_blocker']]],
                 [error['code'], error['cards'].map { it.values_at('id', 'relation') }]
    assert_equal card_confirmation_url(@card, perform: 'move', status_id: @doing.id),
                 error['review_url']
    assert_equal statuses(:acme_plan_todo), @card.reload.status
  end

  test 'an ambiguous pause asks for a waiting status' do
    Status.create!(workflow: @doing.workflow, name: 'Blocked', category: :waiting,
                   colour: 'red', position: 99)
    act('move', verb: 'advance', expected_history_seq: 0)
    error = act('move', verb: 'pause', expected_history_seq: 1,
                        expect: :unprocessable_content).fetch('error')
    assert_equal 'Choose one of the available waiting statuses.', error['message']
    assert_equal 'pause_destination_needed', error['code']
  end

  test 'retry returns the exact token and Undo reverses only that move including its closure' do
    done = statuses(:acme_build_done)
    done.update!(closes_with_outcome: outcomes(:acme_shipped))
    body = { verb: 'move', status_id: done.id, expected_history_seq: 0, key: 'finish' }
    moved = act('move', **body)
    assert_equal 2, moved.dig('data', 'history_seq')
    assert_equal ['closed_on_arrival'], moved['effects'].pluck('code')
    token = moved.fetch('undo_token')
    assert_predicate token, :present?
    act('undo', undo_token: "#{token}x", expect: :unprocessable_content)
    undone = act('undo', undo_token: token)
    assert_nil undone['undo_token']
    assert_equal statuses(:acme_plan_todo).id, undone.dig('data', 'status_id')
    assert_not undone.dig('data', 'closed')
    assert_equal moved, act('move', **body)
    stale = act('undo', undo_token: token, expect: :conflict)
    assert_equal 'undo_stale', stale.dig('error', 'code')
    get("#{@path}/activity", headers:)
    assert_api_response :ok
    assert_equal [['move', 'mcp', true], ['reopen', 'mcp', true],
                  ['close', 'mcp', false], ['move', 'mcp', false]],
                 response.parsed_body['data'].take(4).pluck('action', 'client', 'undo')
  end

  test 'Undo previews and retries report reopening followed by closure at the return status' do
    origin = statuses(:acme_plan_todo)
    origin.update!(closes_with_outcome: outcomes(:acme_wont_do))
    @doing.update!(closes_with_outcome: outcomes(:acme_shipped))
    moved = act('move', verb: 'move', status_id: @doing.id, expected_history_seq: 0)
    body = { undo_token: moved.fetch('undo_token'), key: 'return' }

    preview = act('undo', **body, dry_run: true)
    assert_equal %w[reopened closed_on_arrival], preview['effects'].pluck('code')
    assert_equal "Closed as Won't do.", preview['effects'].last['message']
    assert_equal outcomes(:acme_wont_do).id, preview.dig('data', 'outcome_id')

    undone = act('undo', **body)
    assert_equal preview['effects'], undone['effects']
    assert_equal origin.id, undone.dig('data', 'status_id')
    assert undone.dig('data', 'closed')
    assert_nil undone['undo_token']
    assert_equal undone, act('undo', **body)
  end

  test 'close and reopen compare history and Undo restores the chosen outcome' do
    outcome = outcomes(:acme_shipped)
    closed = act('close', outcome_id: outcome.id, expected_history_seq: 0)
    assert_equal outcome.id, closed.dig('data', 'outcome_id')
    act('reopen', expected_history_seq: 0, expect: :conflict)
    reopened = act('reopen', expected_history_seq: 1)
    assert_nil reopened.dig('data', 'outcome_id')
    act('undo', undo_token: closed.fetch('undo_token'), expect: :conflict)
    restored = act('undo', undo_token: reopened.fetch('undo_token'))
    assert_equal outcome.id, restored.dig('data', 'outcome_id')
    act('close', outcome_id: outcome.id, expected_history_seq: 0, expect: :conflict)
  end

  test 'malformed or wrongly encoded JSON gets the API error object, including on close' do
    auth = headers.merge('Idempotency-Key' => SecureRandom.uuid,
                         'Content-Type' => 'application/json')
    bodies = ['{"dataset_id":', %({"comment": "\xFF\xFE"}).b, '[1,']
    bodies.product(%w[close move]).each do |raw, action|
      post "#{@path}/#{action}", params: raw, headers: auth
      assert_api_response :unprocessable_content
      assert_equal({ 'code' => 'invalid_request', 'message' => 'Send a valid UTF-8 JSON body.',
                     'retryable' => false }, response.parsed_body['error'])
    end
    get('/api/v1/cards?search=%FF', headers:)
    assert_api_response :unprocessable_content
    assert_equal({ 'code' => 'invalid_request', 'message' => 'Send a valid UTF-8 query string.',
                   'retryable' => false }, response.parsed_body['error'])
    post "#{@path}/close?x=%FF", params: '{}', headers: auth
    assert_api_response :unprocessable_content
    assert_equal 'Send a valid UTF-8 query string.', response.parsed_body.dig('error', 'message')
    post '/api/v1/cards', params: '{', headers: auth
    assert_api_response :unprocessable_content
    assert_equal 'invalid_request', response.parsed_body.dig('error', 'code')
    assert_equal 0, @card.reload.history_seq
  end

  test 'close and comment preview together, retry once and leave discussion intact on Undo' do
    body = { outcome_id: outcomes(:acme_shipped).id, expected_history_seq: 0,
             comment: 'Shipped today', key: 'ship' }
    preview = act('close', **body, dry_run: true)
    assert_equal [true, 1], preview['data'].values_at('closed', 'comment_count')
    assert_nil preview['undo_token']
    closed = act('close', **body)
    assert_equal [true, 1, 1], closed['data'].values_at('closed', 'comment_count', 'history_seq')
    assert_equal closed, act('close', **body)
    undone = act('undo', undo_token: closed.fetch('undo_token'))
    assert_equal [false, 1], undone['data'].values_at('closed', 'comment_count')
    get("#{@path}/comments", headers:)
    assert_api_response :ok
    reply = response.parsed_body['data'].sole
    assert_equal ['Shipped today', @operator.id], [reply['body'], reply.dig('author', 'id')]
  end

  test 'close with a comment requires both scopes even for a replay' do
    body = { outcome_id: outcomes(:acme_shipped).id, expected_history_seq: 0 }
    configure('DOGFOOD_API_SCOPES' => 'read,comments:write')
    act('close', **body, comment: 'Done', expect: :forbidden)
    configure
    act('close', **body, key: 'done', comment: 'Done')
    configure('DOGFOOD_API_SCOPES' => 'read,cards:write')
    act('close', **body, key: 'done', comment: 'Done', expect: :forbidden)
    act('reopen', expected_history_seq: 1)
    act('close', **body, expected_history_seq: 2)
  end

  test 'a refused close or invalid comment leaves neither change nor receipt' do
    body = { outcome_id: outcomes(:acme_shipped).id, key: 'ship' }
    stale = act('close', **body, expected_history_seq: 1, comment: 'Done', expect: :conflict)
    assert_equal 'stale_history', stale.dig('error', 'code')
    invalid = act('close', **body, expected_history_seq: 0, comment: " \n ",
                                   expect: :unprocessable_content)
    assert_equal 'invalid', invalid.dig('error', 'code')
    get(@path, headers:)
    assert_api_response :ok
    assert_equal [false, 0, 0],
                 response.parsed_body['data'].values_at('closed', 'history_seq', 'comment_count')
    get("#{@path}/activity", headers:)
    assert_api_response :ok
    assert_equal ['create'], response.parsed_body['data'].pluck('action')
    act('close', **body, expected_history_seq: 0, comment: 'Done')
  end

  test 'relocation changes workflow by status, carries warnings and restores no project' do
    status = statuses(:editorial_pitches)
    project = Project.create!(organisation: organisations(:acme), default_workflow: status.workflow,
                              name: 'Writing')
    status.update!(card_limit: 1)
    Card.create!(organisation: organisations(:acme), project:, creator: @operator, type: :chore,
                 title: 'First', state: status.id)
    body = { expected_history_seq: 0, project_id: project.id, status_id: status.id }
    moved = act('relocate', **body)
    assert_equal ['over_limit'], moved['warnings'].pluck('code')
    assert_equal project.id, moved.dig('data', 'project_id')
    assert_equal status.workflow_id, moved.dig('data', 'workflow_id')
    act('relocate', **body, expect: :conflict)
    restored = act('undo', undo_token: moved.fetch('undo_token'))
    assert_nil restored.dig('data', 'project_id')
    assert_equal statuses(:acme_plan_todo).id, restored.dig('data', 'status_id')
  end

  test 'a source project deleted while a relocation or its Undo waits is a refusal, not a 404' do
    workflow = statuses(:acme_plan_todo).workflow
    source, other = %w[Source Other].map do |name|
      Project.create!(organisation: organisations(:acme), default_workflow: workflow, name:)
    end
    delete = ->(project) { -> { Projects::Destroy.call(project:, actor: nil) } }
    @card.update!(project: source)
    refused = interleaving(Workflow, delete[source]) do
      act('relocate', project_id: other.id, expected_history_seq: 0, expect: :conflict)
    end
    assert_equal 'card_moved', refused.dig('error', 'code')

    back = Project.create!(organisation: organisations(:acme), default_workflow: workflow,
                           name: 'Back')
    @card.update!(project: back)
    moved = act('relocate', project_id: other.id, expected_history_seq: @card.history_seq)
    stale = interleaving(Workflow, delete[back]) do
      act('undo', undo_token: moved.fetch('undo_token'), expect: :conflict)
    end
    assert_equal 'undo_stale', stale.dig('error', 'code')
    assert_equal other.id, @card.reload.project_id
  end

  test 'workflow destinations outside the organisation are not visible' do
    other = statuses(:globex_in_progress)
    act('move', verb: 'move', status_id: other.id, expected_history_seq: 0, expect: :not_found)
    act('relocate', status_id: other.id, expected_history_seq: 0, expect: :not_found)
    act('close', outcome_id: outcomes(:globex_shipped).id, expected_history_seq: 0,
                 expect: :not_found)
  end

  private

    def act(action, expect: :ok, key: SecureRandom.uuid, **body)
      auth = headers.merge('Idempotency-Key' => key, 'X-Codaset-Client' => 'mcp')
      params = body.merge(dataset_id: @dataset.id)
      post "#{@path}/#{action}", params:, headers: auth, as: :json
      assert_api_response expect
      response.parsed_body
    end
end
