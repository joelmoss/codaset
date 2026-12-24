# frozen_string_literal: true

class Api::V1::BaseController < ActionController::API
  # Placeholder domains Seeds::Source::People gives imported contributors.
  IMPORTED = { 'github.invalid' => 'GitHub', 'shortcut.invalid' => 'Shortcut' }.freeze

  around_action :with_dataset_access
  before_action :authenticate
  before_action { require_scope('read') }
  before_action :refuse_nul_query
  before_action :load_dataset

  rescue_from ActiveRecord::RecordNotFound do
    render_error(:not_found, 'not_found', 'Resource not found.')
  end

  # A truncated body, or one that is not UTF-8, must still get an error a client can parse.
  rescue_from ActionDispatch::Http::Parameters::ParseError, ActionController::BadRequest do
    render_invalid_body
  end

  rescue_from ActionController::TooManyRequests do
    render_error(:too_many_requests, 'rate_limited', 'Too many requests. Try again later.',
                 retryable: true)
  end

  # Logging reads the parameters before rescue_from can run, so a body with invalid encoding
  # raises here instead.
  def process_action(...)
    super
  rescue ActionController::BadRequest
    render_invalid_body
  end

  private

    attr_reader :dataset, :api_scopes

    # PostgreSQL cannot compare text containing NUL, so a query value with one would raise.
    def refuse_nul_query
      return if !nul?(request.query_parameters)

      render_error(:unprocessable_content, invalid_query_code,
                   'Query values cannot contain NUL characters.')
    end

    # The code a bad query value gets; actions with their own code for bad input say so.
    def invalid_query_code = 'invalid_request'

    def nul?(value)
      case value
      when Hash then value.any? { |key, field| nul?(key) || nul?(field) }
      when Array then value.any? { nul?(it) }
      when String then value.include?("\0")
      else false
      end
    end

    # Rails raises the same BadRequest for either; reading the query string again tells which.
    def render_invalid_body
      request.query_parameters
      render_error(:unprocessable_content, 'invalid_request', 'Send a valid UTF-8 JSON body.')
    rescue ActionController::BadRequest
      render_error(:unprocessable_content, 'invalid_request', 'Send a valid UTF-8 query string.')
    end

    def with_dataset_access
      response.headers['Cache-Control'] = 'no-store'
      Dogfood::Maintenance.with_access do |admitted|
        if admitted
          yield
        else
          render_error(:service_unavailable, 'unavailable', 'Maintenance in progress.',
                       retryable: true)
        end
      end
    end

    def render_page(records, **, &)
      render_rows(records, **) { |rows| rows.map(&) }
    end

    def render_rows(*collections, by: nil, direction: :asc)
      limit = Integer(params.fetch(:limit, '25').to_s, 10, exception: false)
      if !(limit && (1..100).cover?(limit))
        return render_error(:unprocessable_content, 'invalid_limit', 'Use a limit from 1 to 100.')
      end

      verifier = Rails.application.message_verifier('api-v1-page')
      filters = request.query_parameters.except('limit', 'cursor').sort
      purpose = [Current.user.id, dataset.id, request.path, filters].to_json
      if params.key?(:cursor)
        after = verifier.verified(params[:cursor].to_s, purpose:)
        if !after
          return render_error(:unprocessable_content, 'invalid_cursor',
                              'Restart pagination.')
        end
      end

      order = by ? { by => direction, id: direction } : { id: direction }
      # Activity merges moves and events. Only one page of either can make the cut.
      rows = collections.flat_map do |records|
        records = continue_after(records, after, by, direction) if after
        records.reorder(order).limit(limit + 1).to_a
      end
      if collections.many?
        rows.sort_by! { [it[by], it.id] }
        rows.reverse! if direction == :desc
      end
      page = rows.take(limit)
      if rows.size > limit
        last = page.last
        # Six places, as the column holds, so that the next page starts exactly after this row.
        value = last[by].respond_to?(:iso8601) ? last[by].iso8601(6) : last[by] if by
        key = by ? [value, last.id] : last.id
        next_cursor = verifier.generate(key, purpose:)
      end
      render json: { dataset_id: dataset.id, data: yield(page), next_cursor: }
    end

    def continue_after(records, after, by, direction)
      table = records.klass.arel_table
      return records.where(table[:id].gt(after)) if !by

      # A row comparison, (activity_at, id) < (time, id) say, so an index on the two serves it.
      columns = [table[by], table[:id]]
      first = after.first.is_a?(String) ? Time.iso8601(after.first) : after.first
      values = columns.zip([first, after.last])
                      .map { |column, value| Arel::Nodes.build_quoted(value, column) }
      row = Arel::Nodes::Grouping.new(columns)
      cursor = Arel::Nodes::Grouping.new(values)
      records.where(direction == :desc ? row.lt(cursor) : row.gt(cursor))
    end

    def load_dataset
      @dataset = Dataset.current
      return if dataset

      render_error(:service_unavailable, 'unavailable', 'No dataset is available.', retryable: true)
    end

    def authenticate
      internal = request.get_header('codaset.mcp.access')
      access = internal || Oauth::Grant.authenticate(request, '/api/v1')
      if access
        Current.api_user = access.user
        @api_scopes = access.scopes
        stdio = request.headers['X-Codaset-Client'] == 'mcp'
        Current.api_client = internal || stdio ? 'mcp' : 'cli'
        return
      end

      # Existing CLI installations still use the configured token until OAuth rollout.
      Current.api_user = PrivateAccess.current&.authenticate(request.headers['Authorization'])
      if Current.api_user
        @api_scopes = PrivateAccess.current.api_scopes
        Current.api_client = request.headers['X-Codaset-Client'].presence_in(%w[cli mcp])
        return
      end

      response.headers['WWW-Authenticate'] = 'Bearer'
      render_error(:unauthorized, 'invalid_credentials', 'A valid Bearer credential is required.')
    end

    def require_scope(scope)
      return if api_scopes.include?(scope)

      render_error(:forbidden, 'insufficient_scope', "Requires #{scope} scope.")
    end

    def render_error(status, code, message, retryable: false)
      render json: { error: { code:, message:, retryable: } }, status:
    end

    # Names must be readable. A real account is its email address. An imported contributor
    # (Seeds::Source::People) has a placeholder address that is not theirs, so it is named by its
    # handle and provider instead, never by the .invalid address. The importer's `+` suffix (a
    # Shortcut member ID, or GitHub's `+bot` and `+author`) is dropped; a rare repeated handle
    # leaves a name lookup ambiguous, and the id still tells them apart.
    def person(user)
      local, _at, domain = user.email_address.rpartition('@')
      provider = IMPORTED[domain]
      return { id: user.id, name: user.email_address } if !provider

      handle, _plus, suffix = local.partition('+')
      provider = "#{provider} bot" if provider == 'GitHub' && suffix == 'bot'
      { id: user.id, name: "#{handle} (#{provider})" }
    end
end
