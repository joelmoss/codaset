# frozen_string_literal: true

require 'net/http'

module Seeds::Exporters
  # Repository.issues excludes pull requests. Fetch the first page of each nested connection
  # alongside the issue, then follow only those cursors that have more records.
  class Github::Reader
    ENDPOINT = URI('https://api.github.com/graphql')
    PAGE = 'totalCount pageInfo { hasNextPage endCursor }'
    CONNECTIONS = {
      'comments' => 'id body createdAt updatedAt lastEditedAt author { __typename login }',
      'assignedActors' => '__typename ... on Actor { login }',
      'labels' => 'name',
      'subIssues' => 'url',
      'blockedBy' => 'url',
      'blocking' => 'url'
    }.freeze
    # An overlapping page with an unchanged total repeats one node in place of another.
    UNIQUE = { 'assignedActors' => 'login', 'labels' => 'name', 'subIssues' => 'url',
               'blockedBy' => 'url', 'blocking' => 'url' }.freeze
    ISSUES = <<~GRAPHQL.freeze
      query Issues($owner: String!, $name: String!, $after: String) {
        repository(owner: $owner, name: $name) {
          nameWithOwner
          issues(first: 25, after: $after, states: [OPEN, CLOSED], orderBy: {field: CREATED_AT, direction: ASC}) {
            #{PAGE}
            nodes {
              __typename number url title body state stateReason createdAt updatedAt closedAt
              author { __typename login } parent { url } milestone { title url }
              #{CONNECTIONS.map { |key, fields| "#{key}(first: 20) { #{PAGE} nodes { #{fields} } }" }.join("\n")}
            }
          }
        }
      }
    GRAPHQL

    def initialize(repo, token)
      raise ArgumentError, 'GitHub read token required' if token.blank?

      @repo = repo
      @token = token
    end

    def issues
      records = collect(read(ISSUES).fetch('issues')) do |after|
        read(ISSUES, after:).fetch('issues')
      end
      numbers = Set.new
      comments = Set.new
      records.each do |issue|
        raise Github::Error, 'Duplicate GitHub issue' if !numbers.add?(issue.fetch('number'))

        CONNECTIONS.each_key do |key|
          issue[key] = collect(issue.fetch(key)) do |after|
            next_page(issue.fetch('number'), key, after)
          end
          unique!(issue[key], UNIQUE[key]) if UNIQUE.key?(key)
        end
        issue['assignees'] = issue.delete('assignedActors')
        issue.fetch('comments').each do |comment|
          raise Github::Error, 'Duplicate GitHub comment' if !comments.add?(comment.fetch('id'))
        end
      end
      Github::Records.new(@repo).check!(records)
    # Shapes are checked where they are read, so anything else raised here is a bug in this code.
    rescue KeyError, JSON::ParserError, ArgumentError
      raise Github::Error, 'Incomplete GitHub response', cause: nil
    end

    private

      def unique!(nodes, field)
        values = nodes.pluck(field)
        raise Github::Error, 'Duplicate GitHub node' if values.uniq.size != values.size
      end

      def object(value)
        raise Github::Error, 'Incomplete GitHub response' if !value.is_a?(Hash)

        value
      end

      def collect(page)
        nodes = []
        cursors = Set.new
        total = object(page).fetch('totalCount')
        raise Github::Error, 'Invalid GitHub count' if !total.is_a?(Integer) || total.negative?

        loop do
          raise Github::Error, 'GitHub count changed' if object(page).fetch('totalCount') != total

          batch = page.fetch('nodes')
          raise Github::Error, 'Incomplete GitHub response' if !batch.is_a?(Array)

          nodes.concat(batch.each { object(it) })
          info = object(page.fetch('pageInfo'))
          more = info.fetch('hasNextPage')
          break if more == false

          cursor = info.fetch('endCursor')
          if more != true || batch.empty? || nodes.size >= total || !cursor.is_a?(String) ||
             cursor.blank? || !cursors.add?(cursor)
            raise Github::Error, 'Invalid GitHub pagination'
          end

          page = yield cursor
        end
        raise Github::Error, 'GitHub count mismatch' if nodes.size != total

        nodes
      end

      def next_page(number, key, after)
        query = <<~GRAPHQL
          query Discussion($owner: String!, $name: String!, $number: Int!, $after: String!) {
            repository(owner: $owner, name: $name) {
              nameWithOwner
              issue(number: $number) {
                number
                #{key}(first: 100, after: $after) { #{PAGE} nodes { #{CONNECTIONS.fetch(key)} } }
              }
            }
          }
        GRAPHQL
        issue = object(read(query, number:, after:).fetch('issue'))
        raise Github::Error, 'Unexpected GitHub issue' if issue.fetch('number') != number

        issue.fetch(key)
      end

      def read(query, **variables)
        owner, name = @repo.split('/')
        request = Net::HTTP::Post.new(ENDPOINT)
        request['Authorization'] = "Bearer #{@token}"
        request['Content-Type'] = 'application/json'
        request.body = { query:, variables: { owner:, name:, **variables } }.to_json
        options = { use_ssl: true, open_timeout: 10, read_timeout: 30 }
        response = Net::HTTP.start(ENDPOINT.host, ENDPOINT.port, **options) { it.request(request) }
        status = response.code.to_i
        limited = status == 403 && response['X-RateLimit-Remaining'] == '0'
        if status == 429 || status >= 500 || limited
          raise Github::TransientError, "GitHub temporarily unavailable (HTTP #{status})"
        end
        raise Github::Error, "GitHub read failed (HTTP #{status})" if status != 200

        result = object(JSON.parse(response.body))
        if (errors = result['errors']).present?
          if errors.is_a?(Array) && errors.any? { it.is_a?(Hash) && it['type'] == 'RATE_LIMITED' }
            raise Github::TransientError, 'GitHub rate limit exceeded'
          end

          raise Github::Error, 'GitHub query failed; check Issues read access'
        end
        repository = object(object(result.fetch('data')).fetch('repository'))
        if repository.fetch('nameWithOwner') != @repo
          raise Github::Error, 'Unexpected GitHub repository'
        end

        repository
      rescue Timeout::Error, SocketError, SystemCallError, IOError, Net::HTTPBadResponse
        raise Github::TransientError, 'GitHub connection failed', cause: nil
      end
  end
end
