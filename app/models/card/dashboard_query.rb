# frozen_string_literal: true

# The dashboard and API start from the same visible, countable relation. Callers can add
# presentation joins or pagination after choosing a view.
class Card::DashboardQuery
  VIEWS = {
    'assigned' => 'Assigned to me', 'created' => 'Created by me', 'open' => 'All open',
    'triage' => 'Triage', 'waiting' => 'Waiting', 'ready' => 'Ready',
    'in-progress' => 'In progress', 'recent' => 'Recently updated', 'closed' => 'Closed'
  }.freeze

  def initialize(user:, organisation_id: nil, project_id: nil, children: nil, blocked: nil)
    @user = user
    @scope = Card.visible_to(user).recently_active
    @scope = @scope.where(organisation_id:) if organisation_id.present?
    @scope = @scope.with_filters(children:, blocked:)
    return if project_id.blank?

    @scope = @scope.where(project_id: project_id == 'none' ? nil : project_id)
  end

  def cards(view: 'assigned', search: nil)
    return matching(search.strip) if search.present?
    return @scope if view == 'recent'
    return @scope.where.not(closed_at: nil) if view == 'closed'

    open_cards = @scope.where(closed_at: nil)
    case view
    when 'assigned' then open_cards.where(assignee: @user)
    when 'created' then open_cards.where(creator: @user)
    when 'open' then open_cards
    when 'triage', 'waiting', 'in-progress' then open_cards.in_category(view.tr('-', '_'))
    when 'ready'
      open_cards.in_category(:not_started, statuses: Status.where("name LIKE 'Ready%'"))
    else raise ArgumentError, 'Unknown card view'
    end
  end

  private

    def matching(text)
      pattern = "%#{Card.sanitize_sql_like(text)}%"
      matches = @scope.where('cards.title ILIKE :q OR cards.description ILIKE :q', q: pattern)
      matches.or(@scope.where(id: CardSource.matching_reference(text).select(:card_id)))
             .or(@scope.where(id: CardNumber.matching(text).select(:card_id)))
    end
end
