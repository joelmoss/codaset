# frozen_string_literal: true

require 'test_helper'
require 'test_helpers/api_test_helper'

class HostedMcpTest < ActionDispatch::IntegrationTest
  include ApiTestHelper

  READS = %w[find_next_child get_card get_context get_workflow list_activity list_blocked_cards
             list_blockers list_cards list_children list_comments list_members list_organisations
             list_projects list_related list_workflows search_cards].freeze
  WRITES = %w[create_card create_child edit_card assign_card set_parent reorder_child
              claim_next_child add_blocker remove_blocker add_related remove_related move_card
              relocate_card close_card reopen_card undo_card_action add_comment edit_comment].freeze

  setup do
    @client = Doorkeeper::Application.create!(name: 'Editor', confidential: false,
                                              redirect_uri: 'https://example.org/callback',
                                              scopes: Oauth::SCOPES.join(' '))
    @token = issue_token(Oauth::SCOPES.join(' '))
  end

  test 'independent grants discover only their permitted tools, without a server session' do
    init = rpc('initialize', protocolVersion: '2025-06-18', capabilities: {},
                             clientInfo: { name: 'test', version: '1' })
    assert init.fetch('capabilities').key?('tools')
    assert_nil response.headers['Mcp-Session-Id']
    full = @token
    @token = issue_token('read')
    assert_equal READS.sort, rpc('tools/list').fetch('tools').pluck('name').sort
    @token = full
    assert_equal (READS + WRITES).sort, rpc('tools/list').fetch('tools').pluck('name').sort
    @token = issue_token('read comments:write')
    names = rpc('tools/list').fetch('tools').pluck('name')
    assert_equal (READS + %w[add_comment edit_comment]).sort, names.sort
  end

  test 'clients with identical permissions never share an identity or visible organisations' do
    other = users(:two)
    configure('PRIVATE_ACCESS_EMAILS' => [@operator, other].map(&:email_address).join(','))
    first = @token
    second = issue_token(Oauth::SCOPES.join(' '), other)
    [first, second, first].zip([@operator, other, @operator]).each do |token, user|
      @token = token
      assert_equal user.id, call_tool('get_context').dig('user', 'id')
      visible = call_tool('list_organisations').fetch('data').pluck('id')
      assert_equal user.organisation_ids.sort, visible.sort
    end
  end

  test 'activity text names the parent a card moved to and the one it left' do
    child, first, second = ['Booking form', 'Improve booking', 'Rework booking'].map do |title|
      Card.create!(title:, type: :feature, creator: @operator, organisation: organisations(:acme))
    end
    [first, second].each { Card::SetParent.call(card: child, actor: @operator, parent: it) }

    text = tool('list_activity', ref: child.id).fetch('content').pluck('text').join

    assert_includes text, 'set_parent Improve booking → Rework booking'
  end

  test 'children are created, reordered, listed, removed and put back' do
    parent = new_card
    target = { dataset_id: @dataset.id, card_id: parent.id }
    first, second = %w[One Two].map do |title|
      call_tool('create_child', **target, title:, type: 'bug', project_id: nil,
                                          idempotency_key: title).dig('data', 'id')
    end
    call_tool('reorder_child', **target, child_id: second, before_id: first)
    listed = -> { call_tool('list_children', ref: parent.id).fetch('data').pluck('id') }
    assert_equal [second, first], listed.call
    assert_equal [parent.id], call_tool('list_cards', hide_children: true)['data'].pluck('id')

    child = { dataset_id: @dataset.id, card_id: second }
    removed = tool('set_parent', **child, original_parent_id: parent.id, parent_id: nil)
    token = removed.dig('structuredContent', 'undo_token')
    assert_includes removed.dig('content', 0, 'text'), "Undo token: #{token}"
    assert_equal [first], listed.call
    call_tool('undo_card_action', **child, undo_token: token)
    assert_equal [second, first], listed.call
  end

  test 'a blocker is added, listed from both sides, removed and put back' do
    card = new_card
    blocker = new_card
    link = { dataset_id: @dataset.id, card_id: card.id, blocker_id: blocker.id }
    blockers = -> { call_tool('list_blockers', ref: card.id).fetch('data').pluck('id') }

    call_tool('add_blocker', **link)
    assert_equal [blocker.id], blockers.call
    waiting = call_tool('list_blocked_cards', ref: blocker.id).fetch('data')
    assert_equal [card.id], waiting.pluck('id')
    assert_equal [card.id], call_tool('list_cards', blocked: true).fetch('data').pluck('id')

    call_tool('remove_blocker', **link, dry_run: true)
    assert_equal [blocker.id], blockers.call
    token = call_tool('remove_blocker', **link).fetch('undo_token')
    assert_empty blockers.call
    call_tool('undo_card_action', **link.except(:blocker_id), undo_token: token)
    assert_equal [blocker.id], blockers.call
  end

  test 'a related card is linked, listed from both sides, removed and put back' do
    card = new_card
    other = new_card
    link = { dataset_id: @dataset.id, card_id: card.id, related_id: other.id }
    related = ->(ref) { call_tool('list_related', ref:).fetch('data').pluck('id') }

    call_tool('add_related', **link)
    assert_equal [[other.id], [card.id]], [related.call(card.id), related.call(other.id)]

    call_tool('remove_related', **link, dry_run: true)
    assert_equal [other.id], related.call(card.id)
    token = call_tool('remove_related', **link).fetch('undo_token')
    assert_empty related.call(card.id)
    call_tool('undo_card_action', **link.except(:related_id), undo_token: token)
    assert_equal [other.id], related.call(card.id)
  end

  test 'the next child is found, claimed where it is, and then no longer next' do
    parent = new_card
    child = new_card
    Card::SetParent.call(card: child, actor: @operator, parent:)
    status = child.status
    eligible = [{ workflow_id: status.workflow_id.upcase, status_ids: [status.id.upcase] }]

    found = call_tool('find_next_child', ref: parent.id, eligible:)
    assert_equal child.id, found.dig('data', 'id')
    claim = { dataset_id: found['dataset_id'], card_id: parent.id, child_id: child.id, eligible: }
    call_tool('claim_next_child', **claim, dry_run: true)
    assert_nil child.reload.assignee_id
    claimed = call_tool('claim_next_child', **claim)
    assert_equal [child.id, @operator.id], claimed['data'].values_at('id', 'assignee_id')
    assert_equal status, child.reload.status

    assert_nil call_tool('find_next_child', ref: parent.id, eligible:)['data']
    changed = tool('claim_next_child', **claim)
    assert_equal 'next_child_changed', changed.dig('structuredContent', 'error', 'code')
  end

  test 'a card is found by an old number, shows its new one, and one number can match two' do
    acme = organisations(:acme)
    coda, hue = %w[Codaset Hue].map { Project.create!(name: it, organisation: acme) }
    parent, card = %w[Plan Form].map do |title|
      Card.create!(title:, type: :bug, creator: @operator, project: coda, organisation: acme)
    end
    Card::SetParent.call(card:, actor: @operator, parent:)
    Card::Relocate.call(card:, actor: @operator, project: hue)

    result = tool('get_card', ref: 'coda-2')
    assert_equal %w[HUE-1 CODA-1],
                 result.dig('structuredContent', 'data').values_at('number', 'parent_number')
    text = result.dig('content', 0, 'text')
    assert_includes text, "\nNumber: HUE-1\n"
    assert_includes text, %(\nParent: CODA-1 "Plan" (#{parent.id})\n)

    edit = { dataset_id: @dataset.id, card_id: card.id, changes: { title: 'Booking' },
             originals: { title: 'Form' } }
    preview, saved = [true, false].map do |dry_run|
      tool('edit_card', **edit, dry_run:).dig('content', 0, 'text')
    end
    assert_not_includes preview, 'Number:'
    assert_includes saved, "\nID: #{card.id} · Number: HUE-1 · Dataset: "

    globex = organisations(:globex)
    OrganisationMembership.create!(user: @operator, organisation: globex)
    theirs = Card.create!(title: 'Theirs', type: :bug, creator: @operator, organisation: globex,
                          project: Project.create!(name: 'Codaset', organisation: globex))
    ambiguous = tool('get_card', ref: 'CODA-1')
    assert ambiguous['isError']
    data = ambiguous['structuredContent']
    assert_equal [parent.id, theirs.id].sort, data.dig('candidates', 'data').pluck('id').sort
    assert_equal 'Call again with ref set to the id of a candidate.', data.dig('error', 'next')
  end

  test 'closing a parent with an open child names the page a person finishes it on' do
    parent = new_card
    child = Card.create!(title: 'Still open', type: :bug, creator: @operator,
                         organisation: parent.organisation)
    Card::SetParent.call(card: child, actor: @operator, parent:)

    result = tool('close_card', dataset_id: @dataset.id, card_id: parent.id,
                                outcome_id: outcomes(:acme_shipped).id,
                                expected_history_seq: parent.reload.history_seq)
    error = result.dig('structuredContent', 'error')

    assert_equal ['confirmation_needed', [child.id]], [error['code'], error['cards'].pluck('id')]
    text = result.dig('content', 0, 'text')
    assert_includes text, error.fetch('review_url')
    assert_includes text, %(#{child.id}  "Still open")
  end

  test 'repository filters and explicit project selection find the same newly assigned card' do
    org = organisations(:acme)
    org.update!(name: 'Develop with Style')
    project = Project.create!(organisation: org, default_workflow: workflows(:acme_delivery),
                              name: 'Codaset')
    repo = 'joelmoss/codaset'
    context = call_tool('get_context', repo:)
    projects = call_tool('list_projects', org: context.fetch('organisation')).fetch('data')
    assert_equal project.id, projects.find { it['name'] == context.fetch('project') }.fetch('id')
    members = call_tool('list_members', org: org.id).fetch('data')
    assert_includes members.pluck('id'), @operator.id

    create = { dataset_id: context.fetch('dataset_id'), organisation_id: org.id,
               project_id: project.id, title: 'Delivery', type: 'bug', idempotency_key: 'file' }
    id = call_tool('create_card', **create).dig('data', 'id')
    assert_equal id, call_tool('create_card', **create).dig('data', 'id')
    call_tool('create_card', **create.except(:project_id), idempotency_key: 'outside')
    call_tool('assign_card', dataset_id: @dataset.id, card_id: id, original_assignee_id: nil,
                             assignee_id: @operator.id)

    assert_equal [id], call_tool('list_cards', repo:, assignee: 'me').fetch('data').pluck('id')
    results = call_tool('search_cards', query: 'Delivery', project: project.id)
    assert_equal [id], results.fetch('data').pluck('id')
  end

  test 'comment retries and edits preserve one attributed discussion entry' do
    target = { card_id: new_card.id, dataset_id: @dataset.id }
    reply = target.merge(body: 'First', idempotency_key: 'reply')
    id = call_tool('add_comment', **reply).dig('data', 'id')
    assert_equal id, call_tool('add_comment', **reply).dig('data', 'id')
    call_tool('edit_comment', **target, comment_id: id, original_body: 'First', body: 'Edited')
    comments = call_tool('list_comments', ref: target[:card_id]).fetch('data')
    assert_equal [id, 'Edited'], comments.sole.values_at('id', 'body')
    event = call_tool('list_activity', ref: target[:card_id]).fetch('data').first
    assert_equal ['edit_comment', 'mcp', id], event.values_at('action', 'client', 'comment_id')
  end

  test 'history and Undo returned by one tool work in the next request' do
    card = new_card
    target = { card_id: card.id, dataset_id: @dataset.id }
    workflows = call_tool('list_workflows', org: card.organisation_id).fetch('data')
    assert_includes workflows.pluck('id'), card.workflow.id
    workflow = call_tool('get_workflow', workflow: card.workflow.id).fetch('data')
    outcome = workflow.fetch('outcomes').find { it['id'] == outcomes(:acme_shipped).id }

    moved = call_tool('move_card', **target, verb: 'advance', expected_history_seq: 0)
    closed = call_tool('close_card', **target,
                       outcome_id: outcome.fetch('id'),
                       expected_history_seq: moved.dig('data', 'history_seq'))
    reopened = call_tool('reopen_card', **target,
                         expected_history_seq: closed.dig('data', 'history_seq'))
    relocated = call_tool('relocate_card', **target,
                          status_id: statuses(:editorial_pitches).id,
                          expected_history_seq: reopened.dig('data', 'history_seq'))
    assert_equal statuses(:editorial_pitches).id, relocated.dig('data', 'status_id')
    call_tool('undo_card_action', **target, undo_token: relocated.fetch('undo_token'))
    restored = call_tool('get_card', ref: card.id).fetch('data')
    assert_equal statuses(:acme_plan_doing).id, restored.fetch('status_id')
  end

  test 'a scoped write previews, checks the dataset, and records MCP attribution' do
    card = new_card
    assert_equal @dataset.id, call_tool('get_context').fetch('dataset_id')
    assert_equal 'Plan', call_tool('get_card', ref: card.id).dig('data', 'title')
    edit = { dataset_id: @dataset.id, card_id: card.id, changes: { title: 'Ready' },
             originals: { title: 'Plan' } }
    preview = tool('edit_card', **edit, dry_run: true)
    assert_not preview['isError'], preview.inspect
    assert_equal 'Plan', card.reload.title
    stale = tool('edit_card', **edit, dataset_id: SecureRandom.uuid)
    assert stale['isError']
    assert_equal 'stale_dataset', stale.dig('structuredContent', 'error', 'code')
    assert_equal 'Plan', card.reload.title
    result = tool('edit_card', **edit)
    assert_not result['isError'], result.inspect
    assert_equal 'Ready', card.reload.title
    assert_equal 'mcp', call_tool('list_activity', ref: card.id).dig('data', 0, 'client')
    @token = issue_token('read')
    post_rpc('tools/call', name: 'edit_card', arguments: edit)
    assert response.parsed_body['error'] || response.parsed_body.dig('result', 'isError')
    assert_equal 'Ready', card.reload.title
  end

  test 'malformed tool arguments are JSON-RPC invalid params, not tool errors' do
    assert_invalid_params('list_cards', limit: 101)
    assert_invalid_params('get_card')
    assert_invalid_params('edit_card', card_id: new_card.id)
    listed = rpc('tools/list').fetch('tools').find { it['name'] == 'list_cards' }
    assert_equal 100, listed.dig('inputSchema', 'properties', 'limit', 'maximum')
    missing = tool('get_card', ref: SecureRandom.uuid)
    assert missing['isError']
  end

  private

    def new_card
      Card.create!(organisation: organisations(:acme), creator: @operator, type: :bug,
                   title: 'Plan', state: statuses(:acme_plan_todo).id)
    end

    def call_tool(name, **arguments)
      result = tool(name, **arguments)
      assert_not result['isError'], "#{name}: #{result['content']}"
      result.fetch('structuredContent')
    end

    def assert_invalid_params(name, **arguments)
      post_rpc('tools/call', name:, arguments:)
      assert_response :ok
      assert_equal(-32_602, response.parsed_body.dig('error', 'code'), response.body)
    end

    def issue_token(scope, user = @operator)
      grant = Oauth::Grant.create!(email_address: user.email_address, application: @client,
                                   permissions: scope, resource: "http://#{host}/mcp")
      Doorkeeper::AccessToken.create!(application: @client, resource_owner_id: grant.id,
                                      scopes: scope, expires_in: 900, use_refresh_token: true)
                             .plaintext_token
    end

    def tool(name, **arguments) = rpc('tools/call', name:, arguments:)

    def rpc(method, **params)
      post_rpc(method, **params)
      assert_response :ok
      assert_nil response.parsed_body['error'], response.body
      response.parsed_body.fetch('result')
    end

    def post_rpc(method, **params)
      post '/mcp', as: :json, params: { jsonrpc: '2.0', id: 1, method:, params: },
                   headers: { 'Authorization' => "Bearer #{@token}",
                              'Accept' => 'application/json, text/event-stream' }
    end
end
