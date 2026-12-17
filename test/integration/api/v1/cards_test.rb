# frozen_string_literal: true

require 'test_helper'
require 'test_helpers/api_test_helper'

class ApiCardsTest < ActionDispatch::IntegrationTest
  include ApiTestHelper

  test 'ready uses the dashboard definition and pages by activity, breaking ties by id' do
    statuses(:acme_plan_todo).update!(name: 'Ready for Development')
    older = ticket(activity_at: 1.day.ago)
    time = Time.current
    tied = [ticket(activity_at: time), ticket(activity_at: time)].map(&:id).sort.reverse
    ticket(state: statuses(:acme_build_todo).id)
    get('/api/v1/cards?view=ready&limit=1', headers:)
    assert_api_response :ok
    assert_equal tied.first, response.parsed_body['data'].sole['id']
    cursor = response.parsed_body.fetch('next_cursor')
    get('/api/v1/cards', params: { view: 'ready', cursor: }, headers:)
    assert_api_response :ok
    assert_equal [tied.last, older.id], response.parsed_body['data'].pluck('id')
    assert_nil response.parsed_body['next_cursor']
    get('/api/v1/cards', params: { view: 'open', cursor: }, headers:)
    assert_api_response :unprocessable_content
    get('/api/v1/cards?limit=101', headers:)
    assert_api_response :unprocessable_content
  end

  test 'search crosses presets but intersects explicit filters and never crosses memberships' do
    hit = ticket(description: 'Needle', closed_at: Time.current)
    ticket(title: 'Needle', closed_at: Time.current, assignee: @operator)
    ticket(title: 'Needle', closed_at: Time.current, activity_at: Time.utc(2020))
    ticket(title: 'Needle', closed_at: Time.current, type: :feature)
    ticket(title: 'Needle', closed_at: Time.current, state: statuses(:acme_build_todo).id)
    ticket(title: 'Needle')
    Card.create!(creator: users(:two), title: 'Needle', type: :bug)
    filters = { search: 'needle', view: 'assigned', closed: true, project_id: 'none',
                organisation_id: hit.organisation_id, workflow_id: hit.workflow.id,
                status_id: hit.current_state, category: 'not_started', type: 'bug',
                assignee_id: 'none', creator_id: 'me', active_since: '2021-01-01T00:00:00Z' }
    get('/api/v1/cards', params: filters, headers:)
    assert_api_response :ok
    assert_equal hit.id, response.parsed_body['data'].sole['id']
    get('/api/v1/cards?closed=true&creator_id=me', headers:)
    assert_api_response :ok
    assert_equal 5, response.parsed_body['data'].length
    get('/api/v1/cards?search=needle', headers:)
    assert_api_response :ok
    assert_equal 6, response.parsed_body['data'].length
    get('/api/v1/cards?view=bogus', headers:)
    assert_api_response :unprocessable_content
    get('/api/v1/cards?active_since=yesterday', headers:)
    assert_api_response :unprocessable_content
  end

  test 'a NUL in any query value is refused before it reaches the database' do
    { '/api/v1/cards?search=a%00b' => 'invalid_filter',
      '/api/v1/cards?type[]=bug&search[]=a%00b' => 'invalid_filter',
      '/api/v1/cards?view=open&x[y]=%00' => 'invalid_filter',
      '/api/v1/cards/resolve?ref=a%00b' => 'invalid_reference',
      "/api/v1/cards/#{ticket.id}/comments?cursor=%00" => 'invalid_request' }.each do |path, code|
      get(path, headers:)
      assert_api_response :unprocessable_content
      assert_equal({ 'code' => code, 'message' => 'Query values cannot contain NUL characters.',
                     'retryable' => false }, response.parsed_body['error'], path)
    end
  end

  test 'an impossible calendar date in active_since is an invalid filter, never a shifted one' do
    %w[2026-02-30T00:00:00Z 2026-04-31T00:00:00Z 2025-02-29T12:00:00+01:00].each do |stamp|
      get("/api/v1/cards?active_since=#{CGI.escape(stamp)}", headers:)
      assert_api_response :unprocessable_content
      assert_equal 'invalid_filter', response.parsed_body.dig('error', 'code'), stamp
    end
    get("/api/v1/cards?active_since=#{CGI.escape('2024-02-29T23:59:59+01:00')}", headers:)
    assert_api_response :ok
  end

  test 'whitespace around active_since is an invalid filter, never a server error' do
    [' 2024-01-01T12:00:00Z', "\n2024-01-01T12:00:00Z", '2024-01-01T12:00:00Z '].each do |stamp|
      get("/api/v1/cards?active_since=#{CGI.escape(stamp)}", headers:)
      assert_api_response :unprocessable_content
      assert_equal 'invalid_filter', response.parsed_body.dig('error', 'code'), stamp.inspect
    end
  end

  test 'resolution returns every visible exact candidate and never falls back to prose' do
    first = ticket
    second = ticket(closed_at: Time.current)
    hidden = Card.create!(creator: users(:two), type: :bug, title: 'Hidden')
    [first, second, hidden].zip(%w[one two private]).each do |card, owner|
      card.create_source!(dataset: @dataset, provider: 'github', scope: "#{owner}/demo",
                          external_id: '42', url: "https://github.com/#{owner}/demo/issues/42")
    end
    story = ticket(title: 'demo#42')
    story.create_source!(dataset: @dataset, provider: 'shortcut', scope: 'example',
                         external_id: '123', url: 'https://app.shortcut.com/example/story/123')
    { '42' => [first, second], 'demo#42' => [first, second], 'two/demo#42' => [second],
      first.id => [first], second.source.url => [second], 'sc-123' => [story] }.each do |ref, cards|
      get('/api/v1/cards/resolve', params: { ref: }, headers:)
      assert_api_response :ok
      assert_equal cards.map(&:id).sort, response.parsed_body['data'].pluck('id').sort
    end
    [hidden.id, hidden.source.url, 'private/demo#42', 'demo'].each do |ref|
      get('/api/v1/cards/resolve', params: { ref: }, headers:)
      assert_api_response :not_found
    end
  end

  test 'detail carries edit baselines, semantic actions and the server’s warnings and refusals' do
    blocked = statuses(:acme_plan_doing)
    blocked.update!(requires_assignee: true)
    full = statuses(:acme_plan_done)
    full.update!(card_limit: 1, card_limit_blocks: false)
    ticket(state: full.id)
    card = ticket(description: 'Original')
    card.comments.create!(body: 'Discussion', author: @operator)
    get("/api/v1/cards/#{card.id}", headers:)
    assert_api_response :ok
    detail = response.parsed_body.fetch('data')
    assert_equal ['Original', 0, nil, 1], detail.values_at('description', 'history_seq',
                                                           'assignee_id', 'comment_count')
    assert_equal "http://www.example.com/cards/#{card.id}", detail['url']
    assert_not_includes response.body, 'Discussion'
    actions = detail.fetch('actions')
    assert_includes actions.pluck('verb'), 'close'
    advance = actions.find { it['verb'] == 'advance' }
    assert_equal full.id, advance['status_id']
    assert_equal ['over_limit'], advance.fetch('warnings').pluck('code')
    refusal = actions.find { it['status_id'] == blocked.id }.fetch('refusal')
    assert_equal 'assignee_required', refusal['code']
    assert_equal "Assign someone before moving it to #{blocked.name}.", refusal['message']
    configure('DOGFOOD_API_SCOPES' => 'read')
    get("/api/v1/cards/#{card.id}", headers:)
    assert_api_response :ok
    assert_empty response.parsed_body.dig('data', 'actions')
  end

  test 'discussion pages by creation time and exposes only the author’s editing permission' do
    card = ticket
    mine = card.comments.create!(author: @operator, body: 'Reply')
    card.comments.create!(author: users(:two), body: 'Question', created_at: 1.day.ago)
    path = "/api/v1/cards/#{card.id}/comments"
    get(path, params: { limit: 1 }, headers:)
    assert_api_response :ok
    assert_equal ['Question', false],
                 response.parsed_body['data'].sole.values_at('body', 'editable')
    get(path, params: { cursor: response.parsed_body['next_cursor'] }, headers:)
    assert_api_response :ok
    assert_equal [mine.id, true], response.parsed_body['data'].sole.values_at('id', 'editable')
    assert_nil response.parsed_body['next_cursor']
    organisation_memberships(:one_acme).destroy!
    get(path, headers:)
    assert_api_response :not_found
  end

  test 'discussion breaks creation-time ties by id across pages' do
    card = ticket
    time = Time.current
    tied = Array.new(2) { card.comments.create!(author: @operator, body: 'Tied', created_at: time) }
    later = card.comments.create!(author: @operator, body: 'Later', created_at: time + 1)
    path = "/api/v1/cards/#{card.id}/comments"
    get(path, params: { limit: 1 }, headers:)
    assert_api_response :ok
    assert_equal tied.map(&:id).min, response.parsed_body['data'].sole['id']
    get(path, params: { cursor: response.parsed_body['next_cursor'] }, headers:)
    assert_api_response :ok
    assert_equal [tied.map(&:id).max, later.id], response.parsed_body['data'].pluck('id')
  end

  test 'activity pages across events and moves back to one import instead of initialisation' do
    card = ticket
    card.create_source!(dataset: @dataset, provider: 'github', scope: 'example/demo',
                        external_id: '47', url: 'https://github.com/example/demo/issues/47',
                        initial_status: 'Planning')
    card.comments.create!(body: 'Separate discussion', author: @operator)
    Card::Move.call(card:, actor: @operator, to: statuses(:acme_plan_doing))
    Card::Close.call(card:, actor: @operator, outcome: outcomes(:acme_shipped))
    path = "/api/v1/cards/#{card.id}/activity"
    get(path, params: { limit: 1 }, headers:)
    assert_api_response :ok
    assert_equal 'close', response.parsed_body['data'].sole['action']
    get(path, params: { cursor: response.parsed_body['next_cursor'] }, headers:)
    assert_api_response :ok
    move, import = response.parsed_body['data']
    assert_equal %w[move import], response.parsed_body['data'].pluck('action')
    assert_equal @operator.id, move.dig('actor', 'id')
    assert_equal ['github', 'Planning', '2026-12-01T00:00:00.000Z'],
                 import.values_at('provider', 'status', 'created_at')
    assert_nil response.parsed_body['next_cursor']
    assert_not_includes response.body, 'Separate discussion'
    get("/api/v1/cards/#{card.id}", headers:)
    assert_api_response :ok
    assert_equal ['reopen'], response.parsed_body.dig('data', 'actions').pluck('verb')
    organisation_memberships(:one_acme).destroy!
    [path, "/api/v1/cards/#{card.id}"].each do |hidden|
      get(hidden, headers:)
      assert_api_response :not_found
    end
  end

  private

    def ticket(**attributes)
      Card.create!(title: 'Ticket', organisation: organisations(:acme), type: :bug,
                   creator: @operator, state: statuses(:acme_plan_todo).id, **attributes)
    end
end
