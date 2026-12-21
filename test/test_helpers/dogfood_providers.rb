# frozen_string_literal: true

require 'webmock'

# Controlled HTTP responses for operator tasks. Empty repositories and one archived,
# projectless Shortcut story with a discussion exercise both exporters and the strict loader.
module DogfoodProviders
  extend ActiveSupport::Concern
  include WebMock::API

  included do
    setup do
      Rails.application.load_tasks if !Rake::Task.task_defined?('dogfood:validate')
      WebMock.enable!
      @directory = Pathname(Dir.mktmpdir)
      @settings = {
        'TMPDIR' => @directory.to_s,
        'PRIVATE_ACCESS_EMAILS' => 'operator@example.org',
        'DOGFOOD_OPERATOR_EMAIL' => 'operator@example.org',
        'DOGFOOD_GITHUB_LOGIN' => 'octo',
        'DOGFOOD_SHORTCUT_MEMBER_ID' => 'member-1',
        'DOGFOOD_GITHUB_TOKEN' => 'synthetic-github',
        'SHORTCUT_API_TOKEN' => 'synthetic-shortcut',
        'DOGFOOD_RESET_ENABLED' => 'true'
      }
      @previous = ENV.to_h.slice(*@settings.keys)
      ENV.update(@settings)
    end

    teardown do
      @settings.each_key { ENV[it] = @previous[it] }
      @directory.rmtree
      WebMock.reset!
      WebMock.disable!
    end
  end

  def github(workroom: [])
    stub_request(:post, 'https://api.github.com/graphql')
      .with(headers: { 'Authorization' => 'Bearer synthetic-github' }).to_return do |request|
        name = JSON.parse(request.body).dig('variables', 'name')
        nodes = name == 'workroom' ? workroom : []
        issues = { totalCount: nodes.size, nodes:, pageInfo: { hasNextPage: false } }
        { body: { data: { repository: { nameWithOwner: "joelmoss/#{name}", issues: } } }.to_json }
      end
  end

  def shortcut(duplicate: false)
    configs = Seeds::Exporters.snapshot_sources.values.select { it['provider'] == 'shortcut' }
    workflows = configs.map.with_index do |config, id|
      states = config.fetch('snapshot_statuses').keys.map.with_index do |name, position|
        { name:, id: (id * 10) + position, position:, num_stories: name == 'Complete' ? 1 : 0 }
      end
      { name: config.fetch('shortcut_workflow'), id:, states: }
    end
    areas = ['Bert', 'Ernie', 'Hue', 'Oscar', 'London Site', 'Helpscout']
    values = areas.map.with_index { |value, id| { value:, id: } }
    fields = [{ name: 'Technical Area', id: 1, values: }, { name: 'Product Area', id: 2 }]
    story = { id: 11, workflow_id: 0, workflow_state_id: 6, archived: true, completed: true,
              story_type: 'bug', name: 'confidential title', description: 'confidential body',
              created_at: '2026-01-01T00:00:00Z', owner_ids: [], custom_fields: [],
              app_url: 'https://app.shortcut.com/harleytherapy/story/11' }
    comment = { id: 4, story_id: 11, text: 'confidential', created_at: '2026-01-02T00:00:00Z' }
    base = 'https://api.app.shortcut.com/api/v3/'
    { 'member' => { workspace2: { url_slug: 'harleytherapy' } }, 'workflows' => workflows,
      'members' => [], 'custom-fields' => fields }.each do |path, data|
      stub_request(:get, base + path).with(headers: { 'Shortcut-Token' => 'synthetic-shortcut' })
                                     .to_return(body: data.to_json)
    end
    stub_request(:post, "#{base}stories/search").to_return do |request|
      match = JSON.parse(request.body) == { 'workflow_state_id' => 6, 'archived' => true }
      rows = match ? [story.merge(comment_ids: [4], task_ids: [])] : []
      { status: 201, body: rows.to_json }
    end
    ['is:archived', '!is:archived'].each do |query|
      comments = duplicate ? [comment, comment] : [comment]
      detail = story.merge(comments:, tasks: [], pull_requests: [])
      data = query == 'is:archived' ? [detail] : []
      stub_request(:get, "#{base}search/stories")
        .with(query: { query:, detail: 'full', page_size: '250' })
        .to_return(body: { total: data.size, data:, next: nil }.to_json)
    end
  end
end
