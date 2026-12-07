# frozen_string_literal: true

require 'net/http'

module Seeds
  module Exporters
    # Exports the stories of one Shortcut workflow, open, done and archived, through its REST API,
    # with the token in SHORTCUT_API_TOKEN (put it in .env.local, which `bin/dev` loads). A
    # workspace with several workflows is several sources, one per workflow, that name the same
    # project: Seeds::Source adds each one's workflow to it.
    #
    # The workflow mirrors Shortcut's own rather than being written out in the source's config:
    # its states become the statuses in board order, each given a category by its state's type,
    # and every done state closes with Done, or with the outcome `outcomes` names for it.
    #
    #   provider: shortcut
    #   workspace: harleytherapy   # the slug in app.shortcut.com/<workspace>, for the source's URL
    #   shortcut_workflow: Engineering   # the Shortcut workflow's name
    #   workflow:
    #     name: Engineering stories      # optional, else the Shortcut workflow's own name
    #   outcomes: { Cancelled: Won't do }  # done states that close with other than Done
    #
    # Shortcut's story types are Codaset's. A completed story (one in a done state) closes with its
    # state's outcome, and an archived one that never was as Won't do, on the day it was last
    # updated. Shortcut does not say who closed a story, so a closed card is closed by the source's
    # owner, and a story's first owner is its card's assignee. `people` maps a member's mention
    # name to a handle.
    class Shortcut
      API = URI('https://api.app.shortcut.com/api/v3/')
      CATEGORIES = { 'backlog' => 'triage', 'unstarted' => 'not_started',
                     'started' => 'in_progress', 'done' => 'done' }.freeze
      ARCHIVED = [false, true].freeze
      OUTCOMES = [{ 'name' => 'Done', 'success' => true },
                  { 'name' => "Won't do", 'success' => false }].freeze

      def initialize(config)
        @config = config
      end

      # The file's contents, from the workspace given or, by default, the one the token reads:
      # a Hash of its `workflows`, `members` and `stories`, as the API answers them. Only the
      # source's workflow, and the stories on it, are exported.
      def export(workspace = fetch)
        source_workflow = pick_workflow(workspace.fetch('workflows'))
        states = source_workflow.fetch('states').sort_by { it.fetch('position') }
        @state_names = states.to_h { [it.fetch('id'), it.fetch('name')] }
        @mention_names = workspace.fetch('members').to_h do |member|
          [member.fetch('id'), member.dig('profile', 'mention_name')]
        end

        {
          format: Source::FORMAT,
          source: { provider: 'shortcut', name: slug, url: "https://app.shortcut.com/#{slug}",
                    exported_at: Time.current.iso8601 },
          **@config.slice('organisation', 'project').symbolize_keys,
          workflow: workflow(source_workflow, states),
          owner: handle(@config.fetch('owner')),
          members: @config.fetch('members', []),
          tickets: workspace.fetch('stories')
                            .select { it.fetch('workflow_id') == source_workflow.fetch('id') }
                            .sort_by { it.fetch('id') }.map { ticket(it) }
        }
      end

      private

        def slug = @config.fetch('workspace')

        def pick_workflow(workflows)
          name = @config.fetch('shortcut_workflow')
          workflows.find { it.fetch('name') == name } ||
            raise(ArgumentError, "No Shortcut workflow #{name.inspect}, only " \
                                 "#{workflows.pluck('name').join(', ')}")
        end

        def workflow(source_workflow, states)
          statuses = states.map do |state|
            category = CATEGORIES.fetch(state.fetch('type'))
            { name: state.fetch('name'), category:,
              **(category == 'done' ? { closes: done_outcome(state.fetch('name')) } : {}) }
          end
          name = @config.dig('workflow', 'name') || source_workflow.fetch('name')
          { name:, statuses:, outcomes: OUTCOMES }
        end

        def done_outcome(state_name) = @config.fetch('outcomes', {}).fetch(state_name, 'Done')

        def ticket(story)
          closed_at = if story['completed']
                        story['completed_at']
                      elsif story['archived']
                        story['updated_at']
                      end
          status = @state_names.fetch(story.fetch('workflow_state_id'))
          {
            url: story.fetch('app_url'), title: story.fetch('name'), body: story['description'],
            type: story.fetch('story_type'), status:,
            outcome: closed_at && (story['completed'] ? done_outcome(status) : "Won't do"),
            author: person(story['requested_by_id']),
            assignee: story.fetch('owner_ids', []).first&.then { person(it) },
            closed_by: nil,
            created_at: story.fetch('created_at'), closed_at:
          }
        end

        def person(id) = id && handle(@mention_names.fetch(id))
        def handle(name) = @config.fetch('people', {}).fetch(name, name)

        # The workflow's stories are read state by state, the archived ones and the rest separately,
        # because the story query answers without paging and an unfiltered one is one huge answer.
        def fetch
          workflows = request(:get, 'workflows')
          stories = pick_workflow(workflows).fetch('states').flat_map do |state|
            ARCHIVED.flat_map do |archived|
              request(:post, 'stories/search', workflow_state_id: state.fetch('id'), archived:,
                                               includes_description: true)
            end
          end
          { 'workflows' => workflows, 'members' => request(:get, 'members'), 'stories' => stories }
        end

        def request(verb, path, body = nil)
          token = ENV.fetch('SHORTCUT_API_TOKEN') do
            raise KeyError, 'Set SHORTCUT_API_TOKEN, in .env.local, to export from Shortcut'
          end
          uri = API + path
          request = (verb == :get ? Net::HTTP::Get : Net::HTTP::Post).new(uri)
          request['Shortcut-Token'] = token
          request['Content-Type'] = 'application/json'
          request.body = body.to_json if body
          response = Net::HTTP.start(uri.host, uri.port, use_ssl: true) { it.request(request) }
          if !response.is_a?(Net::HTTPSuccess)
            raise "Shortcut #{verb.upcase} #{path} failed: #{response.code} #{response.body}"
          end

          JSON.parse(response.body)
        end
    end
  end
end
