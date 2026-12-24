# frozen_string_literal: true

# Organisation and project pages retain their three local tabs. The dashboard uses the shared
# API presets and counts cards inside the selected filters, independently of a search.
module ControllerConcerns::CardTabs
  extend ActiveSupport::Concern
  include ControllerConcerns::CardFilters

  TABS = %w[triage assigned created].freeze
  DASHBOARD_PAGE_SIZE = 50

  private

    def load_card_tabs(within: nil)
      if within
        @active_tab = params[:tab].presence_in(TABS) || 'assigned'
        @cards = cards_for(@active_tab, within.cards).recently_active
        @tab_counts = TABS.index_with { cards_for(it, within.cards).count }
      else
        load_dashboard_tabs
      end
      @cards = @cards.with_current_status.includes(:assignee, :creator, :organisation, :project,
                                                   :current_number, :parent)
      Card.count_open_blockers(@cards) if within
    end

    def load_dashboard_tabs
      views = Card::DashboardQuery::VIEWS.keys
      @active_tab = params[:tab].presence_in(views) || 'assigned'
      @dashboard_params = params.permit(:organisation_id, :project_id, :q).to_h.compact_blank
      @dashboard_params.merge!(card_filters)
      @dashboard_params[:tab] = @active_tab
      @dashboard_params[:group] = 'project' if params[:group] == 'project'
      @dashboard_params[:layout] = 'board' if params[:layout] == 'board'
      filters = @dashboard_params.slice(:organisation_id, :project_id, :children, :blocked)
      query = Card::DashboardQuery.new(user: Current.user, **filters.symbolize_keys)
      @cards = query.cards(view: @active_tab, search: @dashboard_params[:q])
      @tab_counts = views.index_with { query.cards(view: it).count }
      @filter_organisations = Current.user.organisations.order(:name).preload(:projects)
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

    def cards_for(tab, scope)
      case tab
      when 'assigned' then scope.where(assignee: Current.user)
      when 'created'  then scope.where(creator: Current.user)
      when 'triage'   then scope.where(closed_at: nil).in_category(:triage)
      end
    end
end
