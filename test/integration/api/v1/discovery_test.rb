# frozen_string_literal: true

require 'test_helper'
require 'test_helpers/api_test_helper'

class DiscoveryTest < ActionDispatch::IntegrationTest
  include ApiTestHelper

  test 'the v1 contract is valid OpenAPI' do
    assert_empty(ApiTestHelper.contract.validate.map { it.fetch('error') })
  end

  test 'workflow detail distinguishes permitted moves, entry requirements and project limits' do
    scheduled = statuses(:editorial_scheduled)
    scheduled.update!(requires_assignee: true, card_limit: 3, card_limit_blocks: true)
    get("/api/v1/workflows/#{scheduled.workflow_id}", headers:)
    assert_api_response :ok
    data = response.parsed_body.fetch('data')
    assert_equal 'restricted', data['movement']
    row = data['statuses'].find { it['id'] == scheduled.id }
    assert_equal [true, 3, true],
                 row.values_at('requires_assignee', 'card_limit', 'card_limit_blocks')
    assert_equal ['Legal'], row.fetch('entry_roles').pluck('name')
    assert_equal [statuses(:editorial_legal_review).id, statuses(:editorial_published).id],
                 row['allowed_destination_ids']
  end

  test 'production context reports permanent data' do
    environment = Rails.env
    Rails.env = 'production'
    get('/api/v1/context', headers:)
    assert_api_response :ok
    assert_not response.parsed_body.fetch('disposable')
  ensure
    Rails.env = environment
  end

  test 'context identifies the configured operator and snapshot, regardless of client claims' do
    get '/api/v1/context', headers: headers.merge('X-Codaset-Client' => users(:two).id)
    assert_api_response :ok
    assert_equal({ 'user' => { 'id' => @operator.id, 'name' => 'one@example.com',
                               'email' => 'one@example.com' }, 'client' => nil,
                   'environment' => 'test', 'disposable' => true, 'dataset_id' => @dataset.id,
                   'imported_at' => '2026-12-01T00:00:00.000Z',
                   'scopes' => %w[read cards:write comments:write],
                   'categories' => %w[triage not_started in_progress waiting done] },
                 response.parsed_body)
    assert_includes response.headers['Cache-Control'], 'no-store'
    get '/api/v1/context', headers: headers.merge('X-Codaset-Client' => 'mcp')
    assert_api_response :ok
    assert_equal 'mcp', response.parsed_body['client']
  end

  test 'only a valid Bearer credential works and only while access is enabled' do
    [{}, { 'Authorization' => "Basic #{@token}" },
     { 'Authorization' => "Bearer #{SecureRandom.hex}" }].each do |invalid|
      get '/api/v1/context', headers: invalid
      assert_api_response :unauthorized
      assert_equal 'Bearer', response.headers['WWW-Authenticate']
      assert_equal 'invalid_credentials', response.parsed_body.dig('error', 'code')
    end
    configure('PRIVATE_ACCESS' => '0')
    get('/api/v1/context', headers:)
    assert_api_response :unauthorized
    configure
    get('/api/v1/context', headers:)
    assert_api_response :ok
  end

  test 'removing then restoring the operator or rotating the token never revives a credential' do
    configure('PRIVATE_ACCESS_EMAILS' => users(:two).email_address)
    configure
    get('/api/v1/context', headers:)
    assert_api_response :unauthorized
    @token = SecureRandom.hex(32)
    configure
    get('/api/v1/context', headers:)
    assert_api_response :ok
    configure('DOGFOOD_API_TOKEN' => nil)
    configure
    get('/api/v1/context', headers:)
    assert_api_response :unauthorized
  end

  test 'a valid credential without read cannot discover context' do
    configure('DOGFOOD_API_SCOPES' => 'cards:write')
    get('/api/v1/context', headers:)
    assert_api_response :forbidden
    assert_equal 'insufficient_scope', response.parsed_body.dig('error', 'code')
  end

  test 'the configured token follows a replacement account and dataset without a restart' do
    @dataset.destroy!
    get('/api/v1/context', headers:)
    assert_api_response :service_unavailable
    assert response.parsed_body.dig('error', 'retryable')
    address = @operator.email_address
    @operator.update!(email_address: 'previous@example.test')
    snapshot = Dataset.create!(imported_at: Time.current)
    get('/api/v1/context', headers:)
    assert_api_response :unauthorized
    replacement = User.create!(email_address: address)
    get('/api/v1/context', headers:)
    assert_api_response :ok
    assert_equal replacement.id, response.parsed_body.dig('user', 'id')
    assert_equal snapshot.id, response.parsed_body['dataset_id']
  end

  test 'people sharing a login get distinct readable names and no .invalid address' do
    acme = organisations(:acme)
    emails = %w[joel@a.com joel@b.com joel@github.invalid joel+42@shortcut.invalid
                dependabot+bot@github.invalid unknown+author@github.invalid]
    people = emails.map do |email|
      User.create!(email_address: email).tap { acme.organisation_memberships.create!(user: it) }
    end
    get("/api/v1/organisations/#{acme.id}/members?limit=100", headers:)
    assert_api_response :ok
    names = response.parsed_body['data'].to_h { [it['id'], it['name']] }
    assert_equal ['joel@a.com', 'joel@b.com', 'joel (GitHub)', 'joel (Shortcut)',
                  'dependabot (GitHub bot)', 'unknown (GitHub)'],
                 names.values_at(*people.map(&:id))
    assert_equal names.size, names.values.uniq.size
    assert_not_includes response.body, '.invalid'

    card = Card.create!(organisation: acme, creator: people[2], assignee: people[3], type: :bug,
                        title: 'Imported')
    card.comments.create!(author: people[2], body: 'From GitHub')
    get("/api/v1/cards/#{card.id}", headers:)
    assert_api_response :ok
    assert_equal ['joel (GitHub)', 'joel (Shortcut)'],
                 response.parsed_body['data'].values_at('creator', 'assignee').pluck('name')
    get("/api/v1/cards/#{card.id}/comments", headers:)
    assert_api_response :ok
    assert_equal(['joel (GitHub)'], response.parsed_body['data'].map { it.dig('author', 'name') })
    get('/api/v1/cards?limit=100', headers:)
    assert_api_response :ok
    assert_not_includes response.body, '.invalid'
  end

  test 'only current memberships expose organisations and their assignable people' do
    get('/api/v1/organisations', headers:)
    assert_api_response :ok
    assert_equal %w[Acme Personal], response.parsed_body['data'].pluck('name').sort
    path = "/api/v1/organisations/#{organisations(:acme).id}/members"
    get(path, headers:)
    assert_api_response :ok
    assert_equal %w[one@example.com two@example.com],
                 response.parsed_body['data'].pluck('name').sort
    organisation_memberships(:one_acme).destroy!
    get(path, headers:)
    assert_api_response :not_found
    assert_equal 'not_found', response.parsed_body.dig('error', 'code')
  end

  test 'projects identify their workflows and active workflow detail includes my roles' do
    project = two_workflow_project
    Project.create!(organisation: organisations(:globex), name: 'Hidden')
    get('/api/v1/projects', headers:)
    assert_api_response :ok
    assert_equal [project.id], response.parsed_body['data'].pluck('id')
    assert_equal project.workflow_ids.sort, response.parsed_body['data'].first['workflow_ids'].sort
    assert_equal project.default_workflow_id,
                 response.parsed_body['data'].first['default_workflow_id']
    get('/api/v1/workflows', params: { organisation_id: organisations(:acme).id }, headers:)
    assert_api_response :ok
    assert_equal ['Bug triage', 'Delivery', 'Editorial', 'Staged delivery'],
                 response.parsed_body['data'].pluck('name').sort
    get("/api/v1/workflows/#{workflows(:acme_editorial).id}", headers:)
    assert_api_response :ok
    assert_equal ['Legal'], response.parsed_body.dig('data', 'roles').pluck('name')
    get("/api/v1/workflows/#{project.default_workflow_id}", headers:)
    assert_api_response :ok
    assert_equal BUG_TRIAGE, response.parsed_body.dig('data', 'statuses').pluck('name', 'category')
    assert_equal ['Done'], response.parsed_body.dig('data', 'outcomes').pluck('name')
    get("/api/v1/workflows/#{workflows(:globex_kanban).id}", headers:)
    assert_api_response :not_found
  end

  test 'opaque pages continue the same collection only and reject oversized requests' do
    get('/api/v1/organisations?limit=1', headers:)
    assert_api_response :ok
    first = response.parsed_body['data'].sole
    cursor = response.parsed_body.fetch('next_cursor')
    get('/api/v1/organisations', params: { cursor: }, headers:)
    assert_api_response :ok
    assert_not_equal first, response.parsed_body['data'].sole
    assert_nil response.parsed_body['next_cursor']
    get('/api/v1/projects', params: { cursor: }, headers:)
    assert_api_response :unprocessable_content
    get('/api/v1/organisations?limit=101', headers:)
    assert_api_response :unprocessable_content
  end
end
