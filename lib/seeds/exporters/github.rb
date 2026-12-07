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
    # author, and is GitHub's own `ghost`'s, as GitHub shows it.
    class Github
      FIELDS = %w[number url title body state stateReason labels createdAt closedAt author
                  assignees comments].freeze
      DELETED_AUTHOR = 'ghost'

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

          JSON.parse(out)
        end

        def ticket(issue, map)
          labels = issue['labels'].pluck('name')
          closed = issue['state'] == 'CLOSED'
          reason = issue['stateReason'].presence || 'COMPLETED'
          {
            url: issue['url'], title: issue['title'], body: issue['body'],
            type: first_label(map.fetch('type'), labels),
            status: if closed && reason == 'COMPLETED'
                      map.dig('status', 'completed')
                    else
                      first_label(map.fetch('status'), labels)
                    end,
            outcome: closed ? map.fetch('outcome').fetch(reason) : nil,
            author: handle(issue.dig('author', 'login')),
            assignee: issue['assignees'].first&.then { handle(it['login']) },
            closed_by: nil,
            created_at: issue['createdAt'], closed_at: closed ? issue['closedAt'] : nil,
            comments: comments(issue)
          }
        end

        def comments(issue)
          issue.fetch('comments', []).reject { it['body'].blank? }.sort_by { it['createdAt'] }
               .map do |comment|
                 { author: handle(comment.dig('author', 'login') || DELETED_AUTHOR),
                   body: comment['body'], created_at: comment['createdAt'] }
               end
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
