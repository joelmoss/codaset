# frozen_string_literal: true

require 'test_helper'
require 'test_helpers/api_test_helper'

class ApiCardWritesTest < ActionDispatch::IntegrationTest
  include ApiTestHelper

  setup do
    @org = organisations(:acme)
    @headers = headers.merge('Idempotency-Key' => SecureRandom.uuid, 'X-Codaset-Client' => 'cli')
    @create = { dataset_id: @dataset.id, organisation_id: @org.id, title: 'Plan', type: 'bug' }
  end

  test 'request logging redacts private content even in rejected nested parameters' do
    fields = { title: 'private-title', description: 'private-description', body: 'private-body',
               original_body: 'private-before', comment: 'private-close',
               originals: { type: 'private-original' }, changes: { description: 'private-edit' } }
    post '/api/v1/cards', params: @create.merge(fields, nested: [fields]), headers: @headers,
                          as: :json
    assert_response :unprocessable_content
    assert_equal @dataset.id, request.filtered_parameters['dataset_id']
    assert_not_includes request.filtered_parameters.to_json, 'private-'
  end

  test 'debug logs redact card content and stored mutation responses' do
    output = StringIO.new
    logger = ActiveSupport::Logger.new(output)
    Rails.logger.broadcast_to(logger)
    post '/api/v1/cards', params: @create.merge(description: 'private-copy'), headers: @headers,
                          as: :json
    assert_api_response :created
    assert_includes output.string, 'ApiMutation'
    assert_not_includes output.string, 'private-copy'
  ensure
    Rails.logger.stop_broadcasting_to(logger)
  end

  test 'a retry checks the current scope, membership and dataset before returning saved data' do
    post '/api/v1/cards', params: @create, headers: @headers, as: :json
    assert_api_response :created
    post '/api/v1/cards', params: @create.merge(title: 'Different'), headers: @headers, as: :json
    assert_api_response :conflict
    assert_equal 'key_conflict', response.parsed_body.dig('error', 'code')
    configure('DOGFOOD_API_SCOPES' => 'read')
    post '/api/v1/cards', params: @create, headers: @headers, as: :json
    assert_api_response :forbidden
    configure
    organisation_memberships(:one_acme).destroy!
    post '/api/v1/cards', params: @create, headers: @headers, as: :json
    assert_api_response :not_found
    @dataset.destroy!
    Dataset.create!(imported_at: Time.current)
    post '/api/v1/cards', params: @create, headers: @headers, as: :json
    assert_api_response :conflict
    assert_equal 'stale_dataset', response.parsed_body.dig('error', 'code')
  end

  test 'a dataset replaced after the request loaded it is stale, not a server error' do
    # The request read the dataset, then a reset replaced it before the receipt was written.
    replaced = Dataset.instantiate('id' => SecureRandom.uuid, 'imported_at' => Time.current)
    original = Dataset.method(:current)
    Dataset.define_singleton_method(:current) { replaced }
    post '/api/v1/cards', params: @create.merge(dataset_id: replaced.id), headers: @headers,
                          as: :json
    assert_api_response :conflict
    assert_equal 'stale_dataset', response.parsed_body.dig('error', 'code')
    assert_not Card.exists?(title: 'Plan')
  ensure
    Dataset.define_singleton_method(:current, original)
  end

  test 'a NUL character in any text field is invalid and never reaches the database' do
    post '/api/v1/cards', params: @create, headers: @headers, as: :json
    card = "/api/v1/cards/#{response.parsed_body.dig('data', 'id')}"
    writes = [
      [:post, '/api/v1/cards', @create.merge(title: "Plan\u0000")],
      [:post, '/api/v1/cards', @create.merge(description: "a\u0000b")],
      [:patch, card, { dataset_id: @dataset.id, changes: { description: "\u0000" },
                       originals: { description: nil } }],
      [:post, "#{card}/comments", { dataset_id: @dataset.id, body: "log\u0000line" }],
      [:post, "#{card}/close", { dataset_id: @dataset.id, expected_history_seq: 0,
                                 outcome_id: outcomes(:acme_shipped).id, comment: "\u0000" }]
    ]
    writes.each_with_index do |(verb, path, body), index|
      2.times do
        send(verb, path, params: body, headers: @headers.merge('Idempotency-Key' => "nul-#{index}"),
                         as: :json)
        assert_api_response :unprocessable_content
        assert_equal 'invalid_request', response.parsed_body.dig('error', 'code'), path
      end
    end
  end

  test 'uppercase UUIDs mean the same ids, so a correct baseline never conflicts' do
    post '/api/v1/cards', params: @create.merge(dataset_id: @dataset.id.upcase), headers: @headers,
                          as: :json
    assert_api_response :created
    path = "/api/v1/cards/#{response.parsed_body.dig('data', 'id')}"
    two = users(:two).id
    claim = { dataset_id: @dataset.id.upcase, original_assignee_id: nil, assignee_id: two.upcase }
    post "#{path}/assign", params: claim, headers: @headers.merge('Idempotency-Key' => 'claim'),
                           as: :json
    assert_api_response :ok
    assert_equal two, response.parsed_body.dig('data', 'assignee_id')
    release = { dataset_id: @dataset.id, original_assignee_id: two.upcase, assignee_id: nil }
    upper = "/api/v1/cards/#{path.split('/').last.upcase}/assign"
    post upper, params: release, headers: @headers.merge('Idempotency-Key' => 'release'), as: :json
    assert_api_response :ok
    assert_nil response.parsed_body.dig('data', 'assignee_id')
    # The same request spelled in lowercase is a replay of that key, not a different request.
    post "#{path}/assign", params: release.merge(original_assignee_id: two),
                           headers: @headers.merge('Idempotency-Key' => 'release'), as: :json
    assert_api_response :ok
    assert_nil response.parsed_body.dig('data', 'assignee_id')
  end

  test 'only JSON with an observed dataset and retry key can write' do
    post '/api/v1/cards', params: @create, headers: @headers
    assert_api_response :unprocessable_content
    post '/api/v1/cards', params: @create, headers:, as: :json
    assert_api_response :unprocessable_content
    post '/api/v1/cards', params: @create.except(:dataset_id), headers: @headers, as: :json
    assert_api_response :unprocessable_content
    post '/api/v1/cards', params: @create.merge(dry_run: 'true'), headers: @headers, as: :json
    assert_api_response :unprocessable_content
    post '/api/v1/cards', params: @create.merge(assignee_id: 'me'), headers: @headers, as: :json
    assert_api_response :unprocessable_content
  end

  test 'activity records the operator separately from the client without advancing Undo history' do
    post '/api/v1/cards', params: @create, headers: @headers, as: :json
    path = "/api/v1/cards/#{response.parsed_body.dig('data', 'id')}"
    edit = { dataset_id: @dataset.id, changes: { type: 'chore' }, originals: { type: 'bug' } }
    patch path, params: edit, headers: @headers.merge('X-Codaset-Client' => 'mcp'), as: :json
    assert_api_response :ok
    claim = { dataset_id: @dataset.id, original_assignee_id: nil, assignee_id: users(:two).id }
    post "#{path}/assign", params: claim, headers: @headers, as: :json
    assert_api_response :ok
    assert_equal 0, response.parsed_body.dig('data', 'history_seq')
    get("#{path}/activity", headers:)
    assert_api_response :ok
    entries = response.parsed_body.fetch('data')
    assert_equal %w[assign edit create], entries.pluck('action')
    assert_equal %w[cli mcp cli], entries.pluck('client')
    assert_equal [@operator.id], entries.map { it.dig('actor', 'id') }.uniq
  end

  test 'conditional claim can be recovered but not repeated by a second agent' do
    post '/api/v1/cards', params: @create, headers: @headers, as: :json
    path = "/api/v1/cards/#{response.parsed_body.dig('data', 'id')}/assign"
    body = { dataset_id: @dataset.id, original_assignee_id: nil, assignee_id: @operator.id }
    post path, params: body.except(:original_assignee_id), headers: @headers, as: :json
    assert_api_response :unprocessable_content
    2.times do
      post path, params: body, headers: @headers, as: :json
      assert_api_response :ok
      assert_equal @operator.id, response.parsed_body.dig('data', 'assignee_id')
    end
    post path, params: body, headers: @headers.merge('Idempotency-Key' => 'second'), as: :json
    assert_api_response :conflict
    post path, params: body.merge(original_assignee_id: @operator.id, assignee_id: nil),
               headers: @headers.merge('Idempotency-Key' => 'unassign'), as: :json
    assert_api_response :ok
    assert_nil response.parsed_body.dig('data', 'assignee_id')
  end

  test 'edits require originals and a UUID, with conflicts distinct from invalid edits' do
    post '/api/v1/cards', params: @create, headers: @headers, as: :json
    path = "/api/v1/cards/#{response.parsed_body.dig('data', 'id')}"
    body = { dataset_id: @dataset.id, changes: { title: 'Ready' }, originals: { title: 'Plan' } }
    patch '/api/v1/cards/sc-42', params: body, headers: @headers, as: :json
    assert_api_response :not_found
    patch path, params: body.except(:originals), headers: @headers, as: :json
    assert_api_response :unprocessable_content
    # An empty baseline is a missing baseline, the same as originals for other fields only.
    [{}, { type: 'bug' }].each_with_index do |originals, index|
      patch path, params: body.merge(originals:),
                  headers: @headers.merge('Idempotency-Key' => "missing-#{index}"), as: :json
      assert_api_response :conflict
      assert_equal 'conflict', response.parsed_body.dig('error', 'code')
    end
    patch path, params: body, headers: @headers, as: :json
    assert_api_response :ok
    assert_equal 'Ready', response.parsed_body.dig('data', 'title')
    patch path, params: body, headers: @headers.merge('Idempotency-Key' => 'another'), as: :json
    assert_api_response :conflict
    assert_equal 'conflict', response.parsed_body.dig('error', 'code')
  end

  test 'preview returns a projected card without committing or spending the key' do
    post '/api/v1/cards', params: @create.merge(dry_run: true), headers: @headers, as: :json
    assert_api_response :created
    assert response.parsed_body.fetch('dry_run')
    get("/api/v1/cards/#{response.parsed_body.dig('data', 'id')}", headers:)
    assert_api_response :not_found
    post '/api/v1/cards', params: @create, headers: @headers, as: :json
    assert_api_response :created
    assert_not response.parsed_body.fetch('dry_run')
  end

  test 'a preview cannot reuse a committed key or replace its receipt' do
    post '/api/v1/cards', params: @create, headers: @headers, as: :json
    saved = assert_api_response(:created)

    post '/api/v1/cards', params: @create.merge(dry_run: true), headers: @headers, as: :json
    assert_equal 'key_conflict', assert_api_response(:conflict).dig('error', 'code')

    post '/api/v1/cards', params: @create, headers: @headers, as: :json
    assert_equal saved, assert_api_response(:created)
  end

  test 'creating over a limit returns the placement warning and retries return the original card' do
    workflow = @org.default_workflow
    workflow.entry_status.update!(card_limit: 1, card_limit_blocks: true)
    Card.create!(creator: @operator, organisation: @org, title: 'First', type: :feature)
    body = @create.merge(workflow_id: workflow.id, assignee_id: @operator.id)
    post '/api/v1/cards', params: body, headers: @headers, as: :json
    assert_api_response :created
    first = response.parsed_body
    assert_equal ['over_limit'], first.fetch('warnings').pluck('code')
    assert_equal @operator.id, first.dig('data', 'assignee_id')
    assert_nil first['undo_token']
    assert_empty first.fetch('effects')
    post '/api/v1/cards', params: body.to_a.reverse.to_h, headers: @headers, as: :json
    assert_api_response :created
    assert_equal first, response.parsed_body
    get('/api/v1/cards', params: { search: 'Plan' }, headers:)
    assert_equal first.dig('data', 'id'), response.parsed_body['data'].sole['id']
  end
end
