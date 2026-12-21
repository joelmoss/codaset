# frozen_string_literal: true

require 'net/http'

module Seeds
  module Exporters
    # Exports the stories of one Shortcut workflow, open, done and archived, through its REST API,
    # with the token in SHORTCUT_API_TOKEN (put it in .env.local, which `bin/dev` loads). A
    # workspace with several workflows is several sources, one per workflow. Snapshot sources
    # share projects and route each story by Technical Area independently of its workflow.
    #
    # Snapshots use snapshot_statuses for placement and closure, independently of Shortcut's
    # completed flag: a completed story can still be awaiting deployment. Development seeds
    # mirror Shortcut's workflow rather than writing it out in the source's config:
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
    # Shortcut's story types are Codaset's. In development, a completed story closes with its
    # state's outcome, and an archived one that never was as Won't do, on the day it was last
    # updated. Shortcut does not say who closed a story, so a closed card is closed by the source's
    # owner, and a story's first owner is its card's assignee. `people` maps a member's mention
    # name to a handle.
    #
    # A story's comments, replies included, become its card's, oldest first; a deleted one is left
    # out. A comment with no author Shortcut knows of, as an integration writes, is the
    # `shortcut` handle's in development. Snapshots use full search pages and verify their
    # discussions against the comment IDs returned by the separate state searches.
    class Shortcut
      API = URI('https://api.app.shortcut.com/api/v3/')
      CATEGORIES = { 'backlog' => 'triage', 'unstarted' => 'not_started',
                     'started' => 'in_progress', 'done' => 'done' }.freeze
      ARCHIVED = [false, true].freeze
      METADATA = %w[archived completed completed_at completed_at_override custom_fields labels
                    label_ids estimate epic_id iteration_id previous_iteration_ids parent_story_id
                    sub_task_story_ids story_links blocked blocker tasks pull_requests
                    external_links].freeze
      UNKNOWN_AUTHOR = 'shortcut'
      RETRIES = 5
      OUTCOMES = [{ 'name' => 'Done', 'success' => true },
                  { 'name' => "Won't do", 'success' => false }].freeze

      # Fetch the pair together. Only split the verified workspace into Source files after
      # reconciling the source stories, while Complete still counts as completed.
      def self.snapshot(sources: Exporters.snapshot_sources, **)
        configs = sources.select { |_, config| config.fetch('provider') == 'shortcut' }
        new(configs.values.fetch(0), **).snapshot(configs)
      end

      def snapshot(configs)
        workspace = Workspace.new(configs.values, method(:request)).read
        configs.transform_values { Shortcut.new(it).export(workspace) }
      ensure
        @connection.finish if @owns_connection && @connection&.started?
      end

      def initialize(config, connection: nil, token: nil, sleeper: Kernel.method(:sleep))
        @config = config
        @connection = connection
        @owns_connection = connection.nil?
        @token = token
        @sleeper = sleeper
      end

      # The file's contents, from the workspace given or, by default, the one the token reads:
      # a Hash of its `workflows`, `members`, `stories` and (for snapshots) `custom_fields`,
      # as the API answers them. Only this source's workflow and its stories are exported.
      def export(workspace = fetch)
        source_workflow = pick_workflow(workspace.fetch('workflows'))
        states = source_workflow.fetch('states').sort_by { it.fetch('position') }
        @state_names = states.to_h { [it.fetch('id'), it.fetch('name')] }
        resolve_areas(workspace.fetch('custom_fields')) if @config['snapshot']
        @mention_names = workspace.fetch('members').to_h do |member|
          [member.fetch('id'), member.dig('profile', 'mention_name')]
        end

        tickets = workspace.fetch('stories')
                           .select { it.fetch('workflow_id') == source_workflow.fetch('id') }
                           .sort_by { it.fetch('id') }.map { ticket(it) }
        source = { provider: 'shortcut', name: slug, url: "https://app.shortcut.com/#{slug}",
                   exported_at: Time.current.iso8601 }
        # The loader reconciles these, so a truncated file cannot replace the dataset.
        if @config['snapshot']
          source[:counts] = { stories: tickets.size, comments: tickets.sum { it[:comments].size } }
        end
        {
          format: Source::FORMAT,
          source:,
          organisation: @config.fetch('organisation'),
          **projects(workspace),
          workflow: workflow(source_workflow, states),
          owner: handle(@config.fetch('owner')),
          members: @config.fetch('members', []),
          tickets:
        }
      end

      private

        def slug = @config.fetch('workspace')

        def projects(workspace)
          return { project: @config.fetch('project') } if !@config['snapshot']

          { custom_fields: workspace.fetch('custom_fields'),
            projects: @config.fetch('technical_areas').values.uniq,
            default_workflow: @config.fetch('default_workflow') }
        end

        def resolve_areas(fields)
          areas = @config.fetch('technical_areas')
          field = fields.select { it['name'] == 'Technical Area' }.sole
          @area_id = field.fetch('id')
          @projects = field.fetch('values').to_h { [it.fetch('id'), areas[it.fetch('value')]] }
        end

        def project_for(story)
          area = story.fetch('custom_fields').find { it['field_id'] == @area_id }
          @projects[area['value_id']] if area
        end

        def pick_workflow(workflows)
          name = @config.fetch('shortcut_workflow')
          workflows.find { it.fetch('name') == name } ||
            raise(ArgumentError, "No Shortcut workflow #{name.inspect}, only " \
                                 "#{workflows.pluck('name').join(', ')}")
        end

        def workflow(source_workflow, states)
          if @config['snapshot']
            statuses = states.map do |state|
              name = state.fetch('name')
              { name:, **snapshot_status(name).symbolize_keys }
            end
            return { name: source_workflow.fetch('name'), statuses:, outcomes: OUTCOMES }
          end

          statuses = states.map do |state|
            category = CATEGORIES.fetch(state.fetch('type'))
            { name: state.fetch('name'), category:,
              **(category == 'done' ? { closes: done_outcome(state.fetch('name')) } : {}) }
          end
          name = @config.dig('workflow', 'name') || source_workflow.fetch('name')
          { name:, statuses:, outcomes: OUTCOMES }
        end

        def done_outcome(state_name) = @config.fetch('outcomes', {}).fetch(state_name, 'Done')

        def snapshot_status(name) = @config.fetch('snapshot_statuses').fetch(name)

        def closure(story, status)
          if @config['snapshot']
            outcome = snapshot_status(status)['closes']
            if story.fetch('archived')
              outcome = story.fetch('completed') ? (outcome || 'Done') : "Won't do"
            end
            return { outcome:,
                     closed_at: outcome && story['completed'] ? story['completed_at'] : nil }
          end

          closed_at = if story['completed']
                        story['completed_at']
                      elsif story['archived']
                        story['updated_at']
                      end
          outcome = story['completed'] ? done_outcome(status) : "Won't do"
          { outcome: closed_at && outcome, closed_at: }
        end

        def metadata(story)
          return {} if !@config['snapshot']

          story.slice(*METADATA).symbolize_keys.merge(project: project_for(story))
        end

        def ticket(story)
          status = @state_names.fetch(story.fetch('workflow_state_id'))
          closure = closure(story, status)
          {
            **metadata(story),
            external_id: story.fetch('id'), updated_at: story['updated_at'],
            # A completed story can still be open, awaiting deployment: that is not a closure.
            source_closed_at: story['completed'] && closure[:outcome] ? story['completed_at'] : nil,
            url: story.fetch('app_url'), title: story.fetch('name'), body: story['description'],
            type: story.fetch('story_type'), status:,
            **closure,
            author: person(story['requested_by_id']),
            **assignment(story),
            closed_by: nil,
            created_at: story.fetch('created_at'),
            comments: comments(story)
          }
        end

        def comments(story)
          story.fetch('comments', [])
               .reject { it['deleted'] || it['text'].blank? }
               .sort_by { [Time.iso8601(it.fetch('created_at')), it.fetch('id')] }
               .map do |comment|
                 author = comment_author(comment['author_id'])
                 { external_id: comment.fetch('id'), updated_at: comment['updated_at'],
                   parent_id: comment['parent_id'], edited_at: edit_time(comment),
                   author:, body: comment.fetch('text'),
                   created_at: comment.fetch('created_at') }
               end
        end

        # v3 comments have no edited_at, so a later updated_at is the only sign of an edit.
        def edit_time(comment)
          updated = comment['updated_at']
          updated if updated && Time.iso8601(updated) > Time.iso8601(comment.fetch('created_at'))
        end

        def assignment(story)
          return { owners: story.fetch('owner_ids').map { person(it) } } if @config['snapshot']

          { assignee: person(story.fetch('owner_ids', []).first) }
        end

        def comment_author(id)
          return person(id) if @config['snapshot']

          @mention_names[id]&.then { handle(it) } || UNKNOWN_AUTHOR
        end

        def person(id)
          return if id.blank?
          return { id:, handle: @mention_names[id] } if @config['snapshot']

          handle(@mention_names.fetch(id))
        end

        def handle(name) = @config.fetch('people', {}).fetch(name, name)

        # The workflow's stories are read state by state, the archived ones and the rest separately,
        # because the story query answers without paging and an unfiltered one is one huge answer.
        def fetch
          raise ArgumentError, 'Use Shortcut.snapshot for both workflows' if @config['snapshot']

          workflows = request(:get, 'workflows')
          stories = pick_workflow(workflows).fetch('states').flat_map do |state|
            ARCHIVED.flat_map do |archived|
              request(:post, 'stories/search', workflow_state_id: state.fetch('id'), archived:,
                                               includes_description: true)
            end
          end
          { 'workflows' => workflows, 'members' => request(:get, 'members'),
            'stories' => stories.map { with_comments(it) } }
        end

        def with_comments(story)
          return story if story.fetch('comment_ids', []).empty?

          story.merge('comments' => request(:get, "stories/#{story.fetch('id')}").fetch('comments'))
        end

        def request(verb, path, body = nil)
          token = @token || ENV.fetch('SHORTCUT_API_TOKEN') do
            raise KeyError, 'Set SHORTCUT_API_TOKEN, in .env.local, to export from Shortcut'
          end
          uri = API + path
          request = (verb == :get ? Net::HTTP::Get : Net::HTTP::Post).new(uri)
          request['Shortcut-Token'] = token
          request['Content-Type'] = 'application/json'
          request.body = body.to_json if body
          label = "#{verb.upcase} #{path.partition('?').first}"
          response = send_request(request, label)
          # The story search POST answers 201 Created, the GET reads 200. Any other status,
          # a bodiless 204 included, has no JSON to read.
          raise "Shortcut #{label} failed: #{response.code}" if %w[200 201].exclude?(response.code)

          JSON.parse(response.body)
        rescue JSON::ParserError
          raise "Invalid Shortcut response for #{label}", cause: nil
        end

        def send_request(request, label)
          RETRIES.times do |attempt|
            response = try_request(request)
            limited = response.is_a?(Net::HTTPTooManyRequests)
            return response if response && !limited && !response.is_a?(Net::HTTPServerError)

            break if attempt == RETRIES - 1

            wait = limited ? (response['Retry-After'].to_i.nonzero? || 60) : 2**attempt
            break if !wait.between?(1, 120)

            warn "Shortcut #{label} retry #{attempt + 1}; waiting #{wait}s"
            @sleeper.call(wait)
          end
          raise "Shortcut #{label} exceeded retry limit"
        end

        def try_request(request)
          connection.request(request)
        rescue Timeout::Error, EOFError, Errno::ECONNRESET, Errno::ECONNREFUSED, Errno::EPIPE,
               SocketError
          nil
        end

        def connection
          @connection ||= Net::HTTP.start(API.host, API.port, use_ssl: true)
        end
    end
  end
end
