# frozen_string_literal: true

class Api::V1::CardFilters
  class Invalid < StandardError
  end
  UUID = /\A\h{8}-\h{4}-\h{4}-\h{4}-\h{12}\z/

  def initialize(params, user)
    @params = params
    @user = user
  end

  def cards
    validate!
    blocked = { 'true' => 'yes', 'false' => 'no' }[@params['blocked']]
    query = Card::DashboardQuery.new(user: @user, organisation_id: @params['organisation_id'],
                                     project_id: @params['project_id'],
                                     children: @params['children'], blocked:)
    default = @params.key?('closed') ? 'recent' : 'open'
    cards = query.cards(view: @params.fetch('view', default), search: @params['search'])
    cards = cards.where(type: @params['type']) if @params.key?('type')
    cards = cards.where(assignee_id: person('assignee_id')) if @params.key?('assignee_id')
    cards = cards.where(creator_id: person('creator_id')) if @params.key?('creator_id')
    cards = cards.where(activity_at: active_since..) if @params.key?('active_since')
    cards = cards.where(closed_at: nil) if @params['closed'] == 'false'
    cards = cards.where.not(closed_at: nil) if @params['closed'] == 'true'
    # The summary joins the current status, never a historical destination.
    cards = cards.with_current_status
    cards = cards.where(statuses: { id: @params['status_id'] }) if @params.key?('status_id')
    if @params.key?('workflow_id')
      cards = cards.where(statuses: { workflow_id: @params['workflow_id'] })
    end
    if @params.key?('category')
      cards = cards.where(statuses: { category: Status.categories.fetch(@params['category']) })
    end
    cards
  end

  private

    def validate!
      allowed = { 'view' => Card::DashboardQuery::VIEWS.keys, 'type' => Card.types.keys,
                  'category' => Status.categories.keys, 'closed' => %w[true false],
                  'blocked' => %w[true false],
                  'organisation_id' => [UUID], 'project_id' => [UUID, 'none'],
                  'status_id' => [UUID], 'workflow_id' => [UUID],
                  'assignee_id' => [UUID, 'me', 'none'], 'creator_id' => [UUID, 'me'],
                  'children' => %w[hidden] }
      @params.except('limit', 'cursor').each do |key, value|
        next if value.is_a?(String) && value.present? &&
                (%w[search active_since].include?(key) || allowed[key]&.any? { it === value })

        raise Invalid, "Invalid card filter: #{key}."
      end
    end

    def person(key)
      id = @params[key]
      return if id == 'none'

      id == 'me' ? @user.id : id
    end

    def active_since
      stamp = @params['active_since']
      # Ruby's RFC 3339 parser tolerates surrounding whitespace; the API takes the bare timestamp.
      raise ArgumentError if stamp.match?(/\A\s|\s\z/)

      time = Time.zone.rfc3339(stamp)
      # Ruby rolls an impossible day such as 30 February over into March rather than raising.
      year, month, day = stamp.match(/\A(\d{4})-(\d{2})-(\d{2})/)&.captures&.map(&:to_i)
      raise ArgumentError if !year || !Date.valid_date?(year, month, day)

      time
    rescue ArgumentError
      raise Invalid, 'Use an RFC 3339 timestamp for active_since.'
    end
end
