# frozen_string_literal: true

# Loads Views::CardWorkspace: the dashboard, or an organisation's or project's page, which are the
# dashboard narrowed to that place. The views are the shared API presets, and count the cards
# inside the selected filters, independently of a search.
module ControllerConcerns::CardTabs
  extend ActiveSupport::Concern
  include ControllerConcerns::CardFilters

  DASHBOARD_PAGE_SIZE = 50

  private

    # `organisation` and `project` are the place, which the page's path already names, so they are
    # neither filters nor in its links.
    def load_card_tabs(organisation: nil, project: nil, default: 'assigned')
      load_dashboard_tabs({ organisation_id: organisation&.id, project_id: project&.id }.compact,
                          default)
      @filter_organisations = Current.user.organisations.order(:name).preload(:projects)
      @filter_organisations = @filter_organisations.where(id: organisation) if organisation
      @grouped = params[:group] == 'project' && !project
      @cards = @cards.with_current_status.with_number
                     .joins('LEFT JOIN workflows ON workflows.id = statuses.workflow_id')
                     .select('workflows.name AS workflow_name')
                     .includes(:assignee, :creator, :organisation, :parent).preload(:source)
      Card.count_open_blockers(@cards)
    end

    def load_dashboard_tabs(place, default)
      views = Card::DashboardQuery::VIEWS.keys
      @active_tab = params[:tab].presence_in(views) || default
      @dashboard_params = params.permit(:organisation_id, :project_id, :q).to_h.compact_blank
                                .except(*place.keys)
      @dashboard_params.merge!(card_filters)
      @dashboard_params[:tab] = @active_tab
      @dashboard_params[:group] = 'project' if params[:group] == 'project'
      @dashboard_params[:layout] = 'board' if params[:layout] == 'board'
      filters = @dashboard_params.slice(:organisation_id, :project_id, :children, :blocked)
      query = Card::DashboardQuery.new(user: Current.user, **filters.symbolize_keys, **place)
      @cards = query.cards(view: @active_tab, search: @dashboard_params[:q])
      @tab_counts = views.index_with { query.cards(view: it).count }
      paginate_dashboard
    end

    # A page of the list, never the whole of it: Recently updated and Closed run to thousands of
    # cards on an imported workspace, and the page re-renders on every write. Counts stay over
    # every card. A page left past the end by deletions shows the last one there is.
    def paginate_dashboard
      @card_total = @cards.count
      @page_count = [@card_total.fdiv(DASHBOARD_PAGE_SIZE).ceil, 1].max
      @page = (Integer(params[:page].to_s, 10, exception: false) || 1).clamp(1, @page_count)
      @cards = @cards.limit(DASHBOARD_PAGE_SIZE).offset((@page - 1) * DASHBOARD_PAGE_SIZE)
    end
end
