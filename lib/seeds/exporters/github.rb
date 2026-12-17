# frozen_string_literal: true

require 'open3'

module Seeds
  module Exporters
    # Exports a GitHub repository's issues, open and closed, through the `gh` CLI, so it reads
    # whatever repositories `gh auth` can.
    #
    # A source's config names the repository and maps its labels onto the source's workflow:
    #
    #   provider: github
    #   repo: owner/name
    #   map:
    #     status:
    #       labels: { needs-info: Needs info, ready-for-agent: Ready for agent }  # first match wins
    #       default: Needs triage    # an issue with none of those labels
    #       completed: Done          # where an issue closed as completed ends up
    #     type:
    #       labels: { bug: bug, enhancement: feature }                            # first match wins
    #       default: chore
    #     outcome: { COMPLETED: Done, NOT_PLANNED: Won't do, DUPLICATE: Duplicate }
    #
    # `outcome` is keyed by GitHub's close reason. An issue closed before GitHub recorded reasons
    # has none, and is read as completed. GitHub does not say who closed an issue in this listing,
    # so a closed card is closed by the source's owner.
    #
    # An issue's comments become its card's, oldest first. One by an account since deleted has no
    # author, and is GitHub's own `ghost`'s, as GitHub shows it. The listing asks for an issue's
    # first 100 comments and no more, so an issue it answers with 100 has its comments read again
    # in full, a page at a time.
    class Github
      FIELDS = %w[number url title body state stateReason labels createdAt updatedAt closedAt author
                  assignees comments].freeze
      DELETED_AUTHOR = 'ghost'
      LISTED_COMMENTS = 100
      # The REST answer, in the listing's shape.
      COMMENT_JQ = '.[] | { author: (if .user then { login: .user.login } else null end), ' \
                   'id: .node_id, body, createdAt: .created_at, updatedAt: .updated_at }'

      def initialize(config)
        @config = config
      end

      # The file's contents, from the issues given or, by default, the repository's.
      def export(issues = fetch)
        map = @config.fetch('map')
        {
          format: Source::FORMAT,
          source: { provider: 'github', name: repo, url: "https://github.com/#{repo}",
                    exported_at: Time.current.iso8601 },
          **@config.slice('organisation', 'project', 'workflow').symbolize_keys,
          owner: handle(@config.fetch('owner')),
          members: @config.fetch('members', []),
          tickets: issues.sort_by { it['number'] }.map { ticket(it, map) }
        }
      end

      private

        def repo = @config.fetch('repo')

        def fetch
          out, err, status = Open3.capture3('gh', 'issue', 'list', '--repo', repo,
                                            '--state', 'all', '--limit', '100000',
                                            '--json', FIELDS.join(','))
          raise "gh issue list --repo #{repo} failed: #{err.strip}" if !status.success?

          JSON.parse(out).map { with_every_comment(it) }
        end

        def with_every_comment(issue)
          return issue if issue.fetch('comments', []).size < LISTED_COMMENTS

          path = "repos/#{repo}/issues/#{issue.fetch('number')}/comments"
          out, err, status = Open3.capture3('gh', 'api', '--paginate', path, '--jq', COMMENT_JQ)
          raise "gh api #{path} failed: #{err.strip}" if !status.success?

          issue.merge('comments' => out.lines.map { JSON.parse(it) })
        end

        def ticket(issue, map)
          labels = issue['labels'].pluck('name')
          closed = issue['state'] == 'CLOSED'
          reason = issue['stateReason'].presence || 'COMPLETED'
          {
            external_id: issue.fetch('number'), updated_at: issue['updatedAt'],
            url: issue['url'], title: issue['title'], body: issue['body'],
            type: first_label(map.fetch('type'), labels),
            status: if closed && reason == 'COMPLETED'
                      map.dig('status', 'completed')
                    else
                      first_label(map.fetch('status'), labels)
                    end,
            outcome: closed ? map.fetch('outcome').fetch(reason) : nil,
            author: person(issue['author']),
            **assignment(issue.fetch('assignees')),
            closed_by: nil,
            created_at: issue['createdAt'], closed_at: closed ? issue['closedAt'] : nil,
            comments: comments(issue)
          }
        end

        def comments(issue)
          issue.fetch('comments', []).reject { it['body'].blank? }.sort_by { it['createdAt'] }
               .map do |comment|
                 author = person(comment['author'])
                 author ||= handle(DELETED_AUTHOR) if !@config['snapshot']
                 { external_id: comment['id'], updated_at: comment['updatedAt'],
                   edited_at: comment['lastEditedAt'], author:,
                   body: comment['body'], created_at: comment['createdAt'] }
               end
        end

        def assignment(assignees)
          return { owners: assignees.map { person(it) } } if @config['snapshot']

          { assignee: person(assignees.first) }
        end

        def person(actor)
          return if actor.nil?

          login = actor['login']
          return handle(login) if !@config['snapshot']
          return if login.blank?

          bot = actor['is_bot'] || actor['type'] == 'Bot' || actor['__typename'] == 'Bot'
          bot && !login.end_with?('[bot]') ? "#{login}[bot]" : login
        end

        # The value of the first label in the mapping's order that the issue carries.
        def first_label(mapping, labels)
          mapping.fetch('labels').find { |label, _| labels.include?(label) }&.last ||
            mapping.fetch('default')
        end

        def handle(login) = @config.fetch('people', {}).fetch(login, login)
    end
  end
end
