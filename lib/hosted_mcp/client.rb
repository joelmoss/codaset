# frozen_string_literal: true

require 'securerandom'

module HostedMcp
  # One tool call's view of Codaset v1, as the stdio server's api.Client. It reads /context once,
  # and every later page, detail or mutation must agree with that dataset.
  class Client
    UUID = /\A[a-f0-9]{8}-(?:[a-f0-9]{4}-){3}[a-f0-9]{12}\z/i
    NUMBER = /\A#?[0-9]+\z/
    KEY = /\A[!-~]{1,128}\z/
    HEADERS = { 'X-Codaset-Client' => 'mcp' }.freeze

    Page = Struct.new(:data, :next_cursor, :dataset_id)

    attr_reader :context, :host

    def self.uuid?(value) = value.is_a?(String) && UUID.match?(value)

    def self.open(api, host)
      new(api, host).tap(&:load_context)
    end

    def initialize(api, host)
      @api = api
      @host = host
    end

    def load_context
      context = get('/context')
      user = context['user']
      raise Error.invalid_response if !user.is_a?(Hash)

      required = [context['dataset_id'], user['id'], context['environment']]
      raise Error.invalid_response if !required.all? { filled?(it) }

      @context = context
    end

    def dataset_id = context['dataset_id']
    def environment = context['environment']
    def scopes = Array(context['scopes'])

    def check(dataset)
      raise Error.invalid_response if !filled?(dataset)
      raise Error.stale_dataset if dataset != dataset_id
    end

    def cards(query, limit:, cursor:) = list('/cards', query, limit:, cursor:)

    def directory(resource, org, limit:, cursor: nil, all: false)
      query = {}
      case resource
      when 'members'
        raise Error.invalid('Specify an organisation with --org.') if !self.class.uuid?(org)

        path = "/organisations/#{org}/members"
      when 'projects', 'workflows'
        query['organisation_id'] = org if filled?(org)
        path = "/#{resource}"
      when 'organisations'
        path = '/organisations'
      else
        raise Error.invalid('Unknown directory.')
      end
      list(path, query, limit:, cursor:, all:)
    end

    def lookup(resource, value, org)
      rows = directory(resource, org, limit: 100, all: true).data
      return match_member(rows, value) if resource == 'members'

      match(rows, value, resource)
    end

    def id(resource, value, org)
      return value if value.to_s.empty? || self.class.uuid?(value)

      lookup(resource, value, org)['id']
    end

    # A continuation cannot identify a unique target, even if there is just one match left.
    def resolve(ref, repo, limit:, cursor:)
      if self.class.uuid?(ref)
        if filled?(cursor)
          raise Error.invalid('Use a candidate cursor only with an ambiguous reference.')
        end

        return ref
      end
      if NUMBER.match?(ref)
        if repo.provider != 'github'
          raise Error.new(2, 'ambiguous',
                          'Use a card number, owner/repo#number or a Codaset UUID without a ' \
                          'GitHub repository.')
        end

        ref = "#{repo.name}##{ref.delete_prefix('#')}"
      end
      page = list('/cards/resolve', { 'ref' => ref }, limit:, cursor:)
      if page.data.empty? && page.next_cursor.nil?
        raise Error.new(4, 'not_found',
                        'No matching card.')
      end

      if page.data.size != 1 || page.next_cursor || filled?(cursor)
        failure = Error.new(2, 'ambiguous',
                            'Multiple cards match. Use the UUID of the one you mean.')
        failure.candidates = page
        raise failure
      end
      page.data.first['id'].tap { raise Error.invalid_response if !self.class.uuid?(it) }
    end

    def detail(resource, id)
      if !(%w[cards workflows].include?(resource) && self.class.uuid?(id))
        raise Error.invalid('Specify a card or workflow UUID.')
      end

      body = get("/#{resource}/#{id}")
      check(body['dataset_id'])
      data = body['data']
      raise Error.invalid_response if !(data.is_a?(Hash) && data['id'].to_s.casecmp?(id))

      data
    end

    def discussion(id, section, limit:, cursor:)
      if !(self.class.uuid?(id) && %w[comments activity].include?(section))
        raise Error.invalid('Specify a card UUID and comments or activity.')
      end

      list("/cards/#{id}/#{section}", {}, limit:, cursor:)
    end

    def linked(id, kind, limit:, cursor:)
      raise Error.invalid('Specify a card UUID.') if !self.class.uuid?(id)

      list("/cards/#{id}/#{kind.dasherize}", {}, limit:, cursor:)
    end

    # A read sent as a POST: it changes nothing, so it carries no idempotency key.
    def next_child(id, eligible)
      raise Error.invalid('Specify a card UUID.') if !self.class.uuid?(id)

      body = request(:post, "/cards/#{id}/next-child",
                     body: { 'dataset_id' => dataset_id, 'eligible' => eligible },
                     headers: { 'Content-Type' => 'application/json' })
      check(body['dataset_id'])
      raise Error.invalid_response if !(body['data'].nil? || body['data'].is_a?(Hash))

      body
    end

    ENDPOINTS = {
      'editCard' => [:patch, ''], 'assignCard' => [:post, '/assign'],
      'moveCard' => [:post, '/move'],
      'relocateCard' => [:post, '/relocate'], 'closeCard' => [:post, '/close'],
      'reopenCard' => [:post, '/reopen'], 'undoCardAction' => [:post, '/undo'],
      'addComment' => [:post, '/comments'], 'createChild' => [:post, '/children'],
      'reorderChild' => [:post, '/children/reorder'], 'setParent' => [:post, '/parent'],
      'addBlocker' => [:post, '/blockers'], 'addRelated' => [:post, '/related'],
      'claimNextChild' => [:post, '/next-child/claim']
    }.freeze

    # The field that names the other card, and the path it goes in.
    REMOVALS = { 'removeBlocker' => %w[blocker_id blockers],
                 'removeRelated' => %w[related_id related] }.freeze

    # Writes always carry an idempotency key. A generated one is returned with every failure that
    # may have committed, so the caller can verify and retry the identical request.
    def mutate(operation, fields, dataset_id:, card_id:, comment_id:, key:, dry_run:)
      check(dataset_id)
      in_path = REMOVALS[operation]&.first
      method, path = endpoint(operation, card_id, comment_id, fields[in_path])
      key = SecureRandom.alphanumeric(26) if key.to_s.empty?
      if !KEY.match?(key)
        raise Error.invalid('Use 1–128 visible ASCII characters for the idempotency key.')
      end

      body = fields.merge('dataset_id' => dataset_id)
      # The API refuses a field it does not expect, and the path already names this one.
      body.delete(in_path)
      body['dry_run'] = true if dry_run
      headers = { 'Content-Type' => 'application/json', 'Idempotency-Key' => key }
      begin
        result = request(method, path, body:, headers:)
        check(result['dataset_id'])
        raise Error.invalid_response if result['dry_run'] != dry_run || !result['data'].is_a?(Hash)
      rescue Error => e
        e.keep_key(key) if e.retryable || e.code == 'invalid_response'
        raise
      end
      message = dry_run ? 'Codaset preview · nothing saved.' : 'Saved in Codaset only.'
      result.merge('environment' => environment, 'idempotency_key' => key,
                   'confirmation' => message)
    end

    private

      def filled?(value) = value.is_a?(String) && !value.empty?

      def endpoint(operation, card_id, comment_id, other_id)
        return [:post, '/cards'] if operation == 'createCard'
        raise Error.invalid('Specify a resolved Codaset card UUID.') if !self.class.uuid?(card_id)

        path = "/cards/#{card_id}"
        if operation == 'editComment'
          if !self.class.uuid?(comment_id)
            raise Error.invalid('Specify a resolved Codaset comment UUID.')
          end

          return [:patch, "#{path}/comments/#{comment_id}"]
        end
        if REMOVALS.key?(operation)
          field, links = REMOVALS[operation]
          raise Error.invalid("Specify a resolved #{field}.") if !self.class.uuid?(other_id)

          return [:delete, "#{path}/#{links}/#{other_id}"]
        end
        method, suffix = ENDPOINTS.fetch(operation) { raise Error.invalid('Unknown mutation.') }
        [method, path + suffix]
      end

      def get(path, query = {}) = request(:get, path, query:)

      def request(method, path, query: {}, body: nil, headers: {})
        # Direct route dispatch skips Rails' HTTP exception middleware. Report a failed dispatch
        # and use the same retry path as a 500, since the write may already have committed.
        response = Rails.error.handle(source: 'hosted_mcp.dispatch', severity: :error) do
          @api.call(method, path, query:, body:, headers: HEADERS.merge(headers))
        end
        raise Error.from_response(500, {}) if !response

        status, data = response
        if !(status == 200 || (method == :post && status == 201))
          raise Error.from_response(status, data)
        end
        raise Error.invalid_response if !data.is_a?(Hash)

        data
      end

      def list(path, query, limit:, cursor:, all: false)
        query = query.dup
        query['limit'] = limit.to_s if limit.to_i.positive?
        query['cursor'] = cursor if filled?(cursor)
        seen = { cursor.to_s => true }
        rows = []
        loop do
          body = get(path, query)
          check(body['dataset_id'])
          data = body['data']
          if !data.is_a?(Array) || !data.all?(Hash) || (limit.to_i.positive? && data.size > limit)
            raise Error.invalid_response
          end

          rows.concat(data)
          next_cursor = body['next_cursor']
          raise Error.invalid_response if !(next_cursor.nil? || next_cursor.is_a?(String))
          return Page.new(rows, next_cursor, body['dataset_id']) if !all || next_cursor.nil?
          raise Error.invalid_response if seen[next_cursor]

          seen[next_cursor] = true
          query['cursor'] = next_cursor
        end
      end

      # A UUID wins over an identical name. Only a single destination can be implicit.
      def match(items, value, what)
        found = nil
        matches = []
        items.each do |item|
          id, name, label = item.values_at('id', 'name', 'label').map(&:to_s)
          return item if !value.to_s.empty? && id.casecmp?(value)
          next if !(value.to_s.empty? || name.casecmp?(value) || label.casecmp?(value))

          matches << "#{label.empty? ? name : label} (#{id})"
          found = item
        end
        case matches.size
        when 0 then raise Error.new(4, 'not_found', "No matching choice for #{what}.")
        when 1 then found
        else raise Error.new(2, 'ambiguous', "Choose #{what} by UUID: #{matches.join(', ')}.")
        end
      end

      # Person names are unique. Prefer the exact name, then a unique login: the part before " ("
      # or "@". One handle can be a person, a bot and a Shortcut user at once.
      def match_member(members, value)
        match(members, value, 'members')
      rescue Error => e
        raise if e.code != 'not_found' || self.class.uuid?(value)

        logins = members.select do |member|
          name = member['name'].to_s
          login = name.include?(' (') ? name.split(' (', 2).first : name.split('@', 2).first.to_s
          !login.empty? && login.casecmp?(value)
        end
        raise if logins.empty?

        match(logins, '', 'members')
      end
  end
end
