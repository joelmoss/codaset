# frozen_string_literal: true

require 'test_helper'

class HostedMcp::ToolsTest < ActiveSupport::TestCase
  DATASET = '0b9a8c2e-4d1f-4a6b-9c3e-1f2a3b4c5d6e'
  CARD = '7c1d2e3f-4a5b-4c6d-8e9f-0a1b2c3d4e5f'
  ORG = '11111111-2222-4333-8444-555555555555'
  PROJECT = '66666666-7777-4888-9999-aaaaaaaaaaaa'
  ALL = %w[read cards:write comments:write].freeze

  # Records every in-process request; unrouted paths fail the test.
  class FakeApi
    attr_reader :calls
    attr_accessor :scopes

    def initialize(routes, scopes)
      @routes = routes
      @scopes = scopes
      @calls = []
    end

    def call(method, path, query: {}, body: nil, headers: {})
      @calls << { method:, path:, query:, body:, headers: }
      return [200, context] if path == '/context'

      route = @routes.fetch([method, path]) { raise "unrouted #{method} #{path}" }
      result = JSON.parse(JSON.generate(route.call(query, body, headers)))
      [result.delete('status') || 200, result]
    end

    def context
      { 'user' => { 'id' => 'u1', 'name' => 'Ada', 'email' => 'ada@example.test' },
        'client' => 'mcp',
        'scopes' => scopes, 'environment' => 'test', 'disposable' => true, 'dataset_id' => DATASET,
        'imported_at' => '2026-12-01T00:00:00Z', 'categories' => %w[triage done] }
    end
  end

  def server(routes = {}, scopes: ALL, granted: scopes)
    @api = FakeApi.new(routes, granted)
    HostedMcp::Tools.build(scopes:, api: @api, host: 'https://codaset.test')
  end

  def rpc(server, method, params = {})
    JSON.parse(server.handle_json(JSON.generate(jsonrpc: '2.0', id: 1, method:, params:)))
  end

  def call(server, name, arguments = {})
    rpc(server, 'tools/call', name:, arguments:)
  end

  def tool_names(server) = rpc(server, 'tools/list').dig('result', 'tools').pluck('name')

  def page(data, next_cursor: nil)
    { 'dataset_id' => DATASET, 'data' => data, 'next_cursor' => next_cursor }
  end

  test 'a failed dispatch returns the key sent with the edit without disclosing the exception' do
    mcp = server({ [:patch, "/cards/#{CARD}"] => ->(*) { raise ActiveRecord::LockWaitTimeout } })
    result = nil
    assert_error_reported(ActiveRecord::LockWaitTimeout) do
      result = call(mcp, 'edit_card', dataset_id: DATASET, card_id: CARD,
                                      changes: { title: 'Ready' }, originals: { title: 'Plan' })
    end
    error = result.dig('result', 'structuredContent', 'error')
    assert error.fetch('retryable')
    key = @api.calls.last.fetch(:headers).fetch('Idempotency-Key')
    assert_equal key, error.fetch('idempotency_key')
    assert_includes error.fetch('next'), key
    assert_not_includes result.to_json, 'LockWaitTimeout'
  end

  test 'a confirmation names the page a person finishes it on, and the cards it is about' do
    review = "https://codaset.test/cards/#{CARD}/confirmation?perform=close"
    cards = [{ id: PROJECT, number: 'CODA-2', title: 'Still open', relation: 'open_child',
               url: 'https://codaset.test/cards/x' }]
    error = { code: 'confirmation_needed', message: 'One is open.', retryable: false,
              review_url: review, cards: }
    mcp = server({ [:post, "/cards/#{CARD}/close"] => ->(*) { { status: 422, error: } } })
    result = call(mcp, 'close_card', dataset_id: DATASET, card_id: CARD, outcome_id: ORG,
                                     expected_history_seq: 0)['result']
    failure = result.dig('structuredContent', 'error')

    assert_equal review, failure['review_url']
    assert_equal 'Still open', failure.dig('cards', 0, 'title')
    assert_includes failure['next'], review
    assert_includes result.dig('content', 0, 'text'),
                    %(\nCODA-2  #{PROJECT}  "Still open" (open child))
  end

  test 'text names a card by its number, then its reference, then its id' do
    summary = ->(card) { HostedMcp::Text.summary({ 'id' => CARD, 'title' => 'Form', **card }) }
    reference = 'joelmoss/codaset#170'
    { "CODA-12  (#{reference})" => { 'number' => 'CODA-12', 'reference' => reference },
      'CODA-12' => { 'number' => 'CODA-12', 'reference' => nil },
      reference => { 'number' => nil, 'reference' => reference },
      CARD => {} }.each do |name, card|
      assert_equal "#{name}  Form", summary.call(card).split('  ·  ').first
    end
  end

  test 'list_projects shows the code, and shortens a long name to keep the id' do
    rows = [{ 'id' => PROJECT, 'name' => 'Codaset', 'code' => 'CODA' },
            { 'id' => ORG, 'name' => 'n' * 200, 'code' => 'LONG' }]
    mcp = server({ [:get, '/projects'] => ->(*) { page(rows) } })
    text = call(mcp, 'list_projects').dig('result', 'content', 0, 'text')
    assert_includes text, %("Codaset (CODA)  #{PROJECT}")
    assert_includes text, %(n (LONG)  #{ORG}")
  end

  test 'a summary marks a blocked card' do
    card = { 'id' => CARD, 'title' => 'Form', 'status' => 'To do', 'open_blocker_count' => 2 }

    assert HostedMcp::Text.summary(card).end_with?('To do  ·  blocked by 2')
    assert_not_includes HostedMcp::Text.summary(card.merge('open_blocker_count' => 0)), 'blocked'
  end

  test 'lists only the tools the granted scopes allow' do
    assert_empty tool_names(server(scopes: []))
    assert_equal 16, tool_names(server(scopes: %w[read])).size
    names = tool_names(server(scopes: %w[read cards:write]))
    assert_equal 32, names.size
    assert_not_includes names, 'add_comment'
    tools = rpc(server(scopes: %w[read cards:write]), 'tools/list').dig('result', 'tools')
    close = tools.find { it['name'] == 'close_card' }
    assert_not close.dig('inputSchema', 'properties').key?('comment')
    assert_equal 34, tool_names(server).uniq.size
  end

  test 'list_children keeps the order given, bounds titles and continues by ref and cursor' do
    rows = [{ 'id' => PROJECT, 'title' => 't' * 600 }, { 'id' => ORG, 'title' => 'Two' }]
    children = ->(*) { page(rows, next_cursor: 'c2') }
    mcp = server({ [:get, "/cards/#{CARD}/children"] => children })
    result = call(mcp, 'list_children', ref: CARD).fetch('result')
    data = result['structuredContent']

    assert_equal({ 'limit' => '10' }, @api.calls.last[:query])
    assert_equal [PROJECT, ORG], data['data'].pluck('id')
    long = data.dig('data', 0)
    assert_equal [512, true], [long['title'].length, long['truncated']]
    following = "Call list_children again with ref #{CARD} and cursor set to next_cursor."
    assert_equal following, data['next']
    assert_includes result.dig('content', 0, 'text'), "#{following} Cursor: c2"
  end

  test 'hide_children leaves children out of a list and a search' do
    mcp = server({ [:get, '/cards'] => ->(*) { page([]) } })
    call(mcp, 'list_cards', hide_children: true)
    assert_equal 'hidden', @api.calls.last.dig(:query, 'children')
    call(mcp, 'search_cards', query: 'Plan', hide_children: true)
    assert_equal 'hidden', @api.calls.last.dig(:query, 'children')
    call(mcp, 'list_cards', hide_children: false)
    assert_not @api.calls.last[:query].key?('children')
  end

  test 'blocked filters a list and a search either way, and null is no filter' do
    mcp = server({ [:get, '/cards'] => ->(*) { page([]) } })
    call(mcp, 'list_cards', blocked: true)
    assert_equal 'true', @api.calls.last.dig(:query, 'blocked')
    call(mcp, 'search_cards', query: 'Plan', blocked: false)
    assert_equal 'false', @api.calls.last.dig(:query, 'blocked')
    call(mcp, 'list_cards', blocked: nil)
    assert_not @api.calls.last[:query].key?('blocked')
  end

  test 'get_card text counts blockers and blocked cards, and marks what a person must confirm' do
    close = { 'verb' => 'close', 'allowed' => true, 'needs_confirmation' => true }
    card = { 'id' => CARD, 'blocker_count' => 3, 'open_blocker_count' => 1,
             'blocked_card_count' => 1, 'actions' => [close] }
    detail = { 'dataset_id' => DATASET, 'data' => card }
    mcp = server({ [:get, "/cards/#{CARD}"] => ->(*) { detail } })
    text = call(mcp, 'get_card', ref: CARD).dig('result', 'content', 0, 'text')
    assert_includes text, "\nBlocked by: 1 open of 3. Call list_blockers with ref #{CARD} to " \
                          "read them.\nBlocks: 1 card. Call list_blocked_cards with ref #{CARD} " \
                          'to read them.'
    assert_includes text, "\n  close · allowed · needs a person to confirm\n"

    card.merge!('blocker_count' => 0, 'open_blocker_count' => 0, 'blocked_card_count' => 2)
    close['needs_confirmation'] = false
    text = call(mcp, 'get_card', ref: CARD).dig('result', 'content', 0, 'text')
    assert_includes text, "\nBlocks: 2 cards."
    assert_no_match(/Blocked by:|to confirm/, text)
  end

  test 'get_card text counts related cards after the cards it blocks' do
    card = { 'id' => CARD, 'blocked_card_count' => 1, 'related_count' => 2 }
    detail = { 'dataset_id' => DATASET, 'data' => card }
    mcp = server({ [:get, "/cards/#{CARD}"] => ->(*) { detail } })
    text = call(mcp, 'get_card', ref: CARD).dig('result', 'content', 0, 'text')
    assert_includes text, "with ref #{CARD} to read them.\nRelated: 2 cards. " \
                          "Call list_related with ref #{CARD} to read them."

    card['related_count'] = 0
    text = call(mcp, 'get_card', ref: CARD).dig('result', 'content', 0, 'text')
    assert_not_includes text, 'Related:'
  end

  test 'find_next_child sends no key, and says which card is next and what it passed over' do
    skipped = [{ 'reason' => 'assigned', 'count' => 1, 'message' => '1 is assigned.' }]
    found = { 'dataset_id' => DATASET, 'skipped' => skipped,
              'workflows_not_given' => [{ 'id' => ORG, 'name' => 'Triage' },
                                        { 'id' => PROJECT, 'name' => 'Build' }],
              'data' => { 'id' => PROJECT, 'title' => "Plan\nSkipped: none",
                          'description' => 'd' * 9000 } }
    mcp = server({ [:post, "/cards/#{CARD}/next-child"] => ->(*) { found } }, scopes: %w[read])
    eligible = [{ workflow_id: ORG, status_ids: [PROJECT] }]
    result = call(mcp, 'find_next_child', ref: CARD, eligible:).fetch('result')

    sent = @api.calls.last
    assert_equal({ 'dataset_id' => DATASET, 'eligible' => eligible.map(&:deep_stringify_keys) },
                 sent[:body])
    assert_not sent[:headers].key?('Idempotency-Key')
    assert_equal [*found.keys, 'environment'].sort, result['structuredContent'].keys.sort
    assert_equal 'test', result.dig('structuredContent', 'environment')
    assert_includes result.dig('structuredContent', 'data', 'next'), 'Call get_card'
    text = result.dig('content', 0, 'text')
    lines = text.lines(chomp: true)
    assert_equal 'Next child: "Plan\nSkipped: none"', lines.first
    assert_operator lines.second, :start_with?, 'Codaset: '
    assert_equal ['Skipped: 1 is assigned.',
                  "No statuses given for: Triage (#{ORG}), Build (#{PROJECT})."], lines.last(2)

    found['data'] = nil
    found['workflows_not_given'] = []
    result = call(mcp, 'find_next_child', ref: CARD, eligible:).fetch('result')
    assert_equal "No child can be taken now.\nSkipped: 1 is assigned.",
                 result.dig('content', 0, 'text')

    found['skipped'] = []
    result = call(mcp, 'find_next_child', ref: CARD, eligible:).fetch('result')
    assert_equal 'This card has no children.', result.dig('content', 0, 'text')
  end

  test 'get_card text shows the parent quoted, and progress over the children' do
    card = { 'id' => CARD, 'parent_id' => PROJECT, 'parent' => "Plan\nActions: none",
             'child_count' => 3, 'closed_child_count' => 1 }
    detail = { 'dataset_id' => DATASET, 'data' => card }
    mcp = server({ [:get, "/cards/#{CARD}"] => ->(*) { detail } })
    text = call(mcp, 'get_card', ref: CARD).dig('result', 'content', 0, 'text')
    assert_includes text, %(\nParent: "Plan\\nActions: none"  #{PROJECT}\n)
    assert_includes text, "\nChildren: 1 of 3 closed. Call list_children with ref #{CARD}"

    card.replace('id' => CARD, 'parent_id' => nil, 'parent' => nil, 'child_count' => 0,
                 'closed_child_count' => 0)
    text = call(mcp, 'get_card', ref: CARD).dig('result', 'content', 0, 'text')
    assert_no_match(/Parent:|Children:/, text)
  end

  test 'reorder_child takes exactly one of before_id and after_id' do
    target = { dataset_id: DATASET, card_id: CARD, child_id: PROJECT }
    [{}, { before_id: ORG, after_id: ORG }].each do |places|
      response = call(server, 'reorder_child', **target, **places)
      assert_equal(-32_602, response.dig('error', 'code'))
      assert_empty @api.calls
    end
  end

  test 'get_context is unscoped by default and accepts a recognised repo' do
    result = call(server, 'get_context').fetch('result')
    data = result['structuredContent']
    assert_equal ['none', '', DATASET, 'mcp', false],
                 data.values_at('origin', 'repository', 'dataset_id', 'client', 'read_only')
    assert_equal 'mcp', @api.calls.first[:headers]['X-Codaset-Client']

    result = call(server(scopes: %w[read]), 'get_context', repo: 'JoelMoss/Codaset')
    data = result.dig('result', 'structuredContent')
    assert_equal ['joelmoss/codaset', 'explicit', 'github', 'Codaset', true],
                 data.values_at('repository', 'origin', 'provider', 'project', 'read_only')

    failure = call(server, 'get_context', repo: 'someone/else').fetch('result')
    assert failure['isError']
    assert_equal 'invalid_arguments', failure.dig('structuredContent', 'error', 'code')
  end

  test 'an explicit repo scopes list_cards to its project and resolves bare numbers' do
    routes = {
      [:get, '/organisations'] => ->(*) { page([{ 'id' => ORG, 'name' => 'Develop with Style' }]) },
      [:get, '/projects'] => lambda { |*|
        page([{ 'id' => PROJECT, 'name' => 'Codaset', 'organisation_id' => ORG }])
      },
      [:get, '/cards'] => lambda { |*|
        page([{ 'id' => CARD, 'reference' => 'joelmoss/codaset#42', 'title' => 'Fix' }])
      },
      [:get, '/cards/resolve'] => ->(*) { page([{ 'id' => CARD }]) },
      [:get, "/cards/#{CARD}/comments"] => ->(*) { page([]) }
    }
    mcp = server(routes)
    call(mcp, 'list_cards', repo: 'joelmoss/codaset', view: 'open')
    query = @api.calls.find { it[:path] == '/cards' }[:query]
    assert_equal({ 'view' => 'open', 'project_id' => PROJECT, 'limit' => '10' }, query)

    call(mcp, 'list_cards')
    assert_equal({ 'limit' => '10' }, @api.calls.rfind { it[:path] == '/cards' }[:query])

    unscoped = call(mcp, 'list_comments', ref: '42').fetch('result')
    assert_equal 'ambiguous', unscoped.dig('structuredContent', 'error', 'code')
    call(mcp, 'list_comments', ref: '#42', repo: 'joelmoss/codaset')
    request = @api.calls.find { it[:path] == '/cards/resolve' }
    assert_equal 'joelmoss/codaset#42', request.dig(:query, 'ref')
  end

  test 'ambiguous references list candidates in the text fallback' do
    candidates = [{ 'id' => CARD, 'title' => 'One' }, { 'id' => PROJECT, 'title' => 'Two' }]
    mcp = server({ [:get, '/cards/resolve'] => ->(*) { page(candidates, next_cursor: 'c2') } })
    result = call(mcp, 'get_card', ref: 'sc-1').fetch('result')
    assert result['isError']
    assert_equal 'c2', result.dig('structuredContent', 'candidates', 'next_cursor')
    text = result.dig('content', 0, 'text')
    assert_includes text, %("#{CARD}  #{CARD}  One  ·   / No project  ·  ")
    assert_includes text, 'candidate_cursor c2'
  end

  test 'long comments continue by comment id' do
    comment = { 'id' => PROJECT, 'card_id' => CARD, 'body' => "#{'a' * 8192}tail",
                'author' => { 'name' => 'Ada' } }
    mcp = server({ [:get, "/cards/#{CARD}/comments"] => ->(*) { page([comment]) } })
    data = call(mcp, 'list_comments', ref: CARD).dig('result', 'structuredContent', 'data', 0)
    assert_equal({ PROJECT => 8192 }, data['next_text_offsets'])

    data = call(mcp, 'list_comments', ref: CARD, text_offsets: { PROJECT => 8192 })
           .dig('result', 'structuredContent', 'data', 0)
    assert_equal 'tail', data['body']
    assert_nil data['truncated']
  end

  test 'following get_card next_text_offsets finishes every field without restarting one' do
    card = { 'id' => CARD, 'title' => 't' * 9000, 'description' => 'd' * 17_000 }
    detail = { 'dataset_id' => DATASET, 'data' => card }
    mcp = server({ [:get, "/cards/#{CARD}"] => ->(*) { detail } })
    title = +''
    description = +''
    args = { ref: CARD }
    pages = 0
    loop do
      pages += 1
      data = call(mcp, 'get_card', **args).dig('result', 'structuredContent', 'data')
      title << data['title']
      description << data['description']
      break if !data['next_text_offsets']

      args = { ref: CARD, text_offsets: data['next_text_offsets'] }
    end
    assert_equal 3, pages
    assert_equal card['title'], title
    assert_equal card['description'], description

    data = call(mcp, 'get_card', ref: CARD, text_offsets: { description: 8192 })
           .dig('result', 'structuredContent', 'data')
    assert_equal card['title'][0, 8192], data['title']
  end

  test 'get_card text counts every activity row when moves are included' do
    rows = [{ 'id' => PROJECT, 'action' => 'comment' }, { 'id' => ORG, 'action' => 'comment' }]
    detail = { 'dataset_id' => DATASET, 'data' => { 'id' => CARD } }
    mcp = server({ [:get, "/cards/#{CARD}"] => ->(*) { detail },
                   [:get, "/cards/#{CARD}/activity"] => ->(*) { page(rows) } })
    result = call(mcp, 'get_card', ref: CARD, include: %w[activity moves]).fetch('result')
    assert_includes result.dig('content', 0, 'text'), 'activity: 2 on this page'
    assert_empty Array(result.dig('structuredContent', 'data', 'moves', 'data'))
  end

  test 'writes send canonical ids with a key and keep the key when the outcome is unknown' do
    reopen = lambda do |_query, body, headers|
      assert_equal({ 'expected_history_seq' => 3, 'dataset_id' => DATASET }, body)
      assert_match(/\A[!-~]{26}\z/, headers['Idempotency-Key'])
      { 'status' => 503,
        'error' => { 'code' => 'unavailable', 'message' => 'Try later.', 'retryable' => true } }
    end
    mcp = server({ [:post, "/cards/#{CARD}/reopen"] => reopen })
    error = call(mcp, 'reopen_card', dataset_id: DATASET.upcase, card_id: CARD.upcase,
                                     expected_history_seq: 3)
            .dig('result', 'structuredContent', 'error')
    assert_equal ['unavailable', true], error.values_at('code', 'retryable')
    assert_equal @api.calls.last[:headers]['Idempotency-Key'], error['idempotency_key']
    assert_includes error['next'], 'identical'
  end

  test 'writes refuse a stale dataset or a revoked scope before sending' do
    mcp = server
    other = '00000000-0000-4000-8000-000000000000'
    stale = call(mcp, 'reopen_card', dataset_id: other, card_id: CARD, expected_history_seq: 1)
    assert_equal 'stale_dataset', stale.dig('result', 'structuredContent', 'error', 'code')

    @api.scopes = %w[read cards:write]
    revoked = call(mcp, 'add_comment', dataset_id: DATASET, card_id: CARD, body: 'Hi',
                                       idempotency_key: 'k1')
    assert_equal 'insufficient_scope', revoked.dig('result', 'structuredContent', 'error', 'code')
    assert_equal ['/context'], @api.calls.pluck(:path).uniq
  end

  test 'move_card rejects a verb without its status as invalid params' do
    response = call(server, 'move_card', dataset_id: DATASET, card_id: CARD, verb: 'move',
                                         expected_history_seq: 1)
    assert_equal(-32_602, response.dig('error', 'code'))
    assert_empty @api.calls
  end

  test 'a saved comment reports its key and confirmation' do
    saved = lambda do |_query, body, headers|
      assert_equal 'k1', headers['Idempotency-Key']
      assert_equal({ 'body' => 'Hi', 'dataset_id' => DATASET }, body)
      { 'status' => 201, 'dataset_id' => DATASET, 'dry_run' => false,
        'data' => { 'id' => PROJECT, 'card_id' => CARD, 'body' => 'Hi' } }
    end
    mcp = server({ [:post, "/cards/#{CARD}/comments"] => saved })
    result = call(mcp, 'add_comment', dataset_id: DATASET, card_id: CARD, body: 'Hi',
                                      idempotency_key: 'k1')
             .fetch('result')
    assert_equal ['Saved in Codaset only.', 'k1'],
                 result['structuredContent'].values_at('confirmation', 'idempotency_key')
    assert_includes result.dig('content', 0, 'text'), "Card: #{CARD}"
  end
end
