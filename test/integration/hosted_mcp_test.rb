# frozen_string_literal: true

require 'test_helper'
require 'test_helpers/api_test_helper'

class HostedMcpTest < ActionDispatch::IntegrationTest
  include ApiTestHelper

  READS = %w[get_card get_context get_workflow list_activity list_cards list_comments list_members
             list_organisations list_projects list_workflows search_cards].freeze
  WRITES = %w[create_card edit_card assign_card move_card relocate_card close_card reopen_card
              undo_card_action add_comment edit_comment].freeze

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

  test 'a scoped write previews, checks the dataset, and records MCP attribution' do
    card = Card.create!(organisation: organisations(:acme), creator: @operator, type: :bug,
                        title: 'Plan', state: statuses(:acme_plan_todo).id)
    context = tool('get_context')
    assert_includes context.to_json, @dataset.id
    assert_includes tool('get_card', ref: card.id).to_json, 'Plan'
    edit = { dataset_id: @dataset.id, card_id: card.id, changes: { title: 'Ready' },
             originals: { title: 'Plan' } }
    preview = tool('edit_card', **edit, dry_run: true)
    assert_not preview['isError'], preview.inspect
    assert_equal 'Plan', card.reload.title
    stale = tool('edit_card', **edit, dataset_id: SecureRandom.uuid)
    assert stale['isError']
    assert_includes stale.to_json, 'stale_dataset'
    assert_equal 'Plan', card.reload.title
    result = tool('edit_card', **edit)
    assert_not result['isError'], result.inspect
    assert_equal 'Ready', card.reload.title
    assert_includes tool('list_activity', ref: card.id).to_json, 'mcp'
    @token = issue_token('read')
    post_rpc('tools/call', name: 'edit_card', arguments: edit)
    assert response.parsed_body['error'] || response.parsed_body.dig('result', 'isError')
    assert_equal 'Ready', card.reload.title
  end

  private

    def issue_token(scope)
      grant = Oauth::Grant.create!(email_address: @operator.email_address, application: @client,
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
