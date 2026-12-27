# frozen_string_literal: true

module Views
  # Card views, filters, search, and the list and board they show: the dashboard, and the same
  # narrowed to an organisation or a project (ControllerConcerns::CardTabs loads it). Each page
  # says where its links go, what its rail adds and which filters it offers.
  class CardWorkspace < Application
    controller_variable :cards, :active_tab, :tab_counts, :grouped
    controller_variable imported_at: { allow_undefined: true }
    controller_variable :dashboard_params, :filter_organisations, :card_total, :page, :page_count

    register_element :card_dashboard

    VIEWS = ::Card::DashboardQuery::VIEWS
    ICONS = {
      'assigned' => 'M16 8a4 4 0 1 1-8 0 4 4 0 0 1 8 0ZM4 21v-2a5 5 0 0 1 5-5h6a5 5 0 0 1 5 5v2',
      'created' => 'M5 14 16 3l5 5L10 19l-7 2 2-7Zm8-8 5 5',
      'open' => 'M3 14h5l2 3h4l2-3h5M3 14l4-10h10l4 10v6H3Z',
      'triage' => 'M4 5h16M7 12h10m-7 7h4',
      'waiting' => 'M21 12a9 9 0 1 1-18 0 9 9 0 1 1 18 0Zm-12-3v6m6-6v6',
      'ready' => 'M4 12h16m-7-7 7 7-7 7',
      'in-progress' => 'M12 3a9 9 0 1 0 9 9M12 3v9h9a9 9 0 0 0-9-9Z',
      'recent' => 'M3 12a9 9 0 1 1 9 9 9 9 0 0 1-9-9Zm9-5v5l4 2',
      'closed' => 'M3 12a9 9 0 1 1 9 9 9 9 0 0 1-9-9Zm5 0 3 3 5-6',
      'filter' => 'M3 7h4m4 0h10M3 17h10m4 0h4M7 5h4v4H7Zm6 10h4v4h-4Z',
      'search' => 'M17 10a7 7 0 1 1-14 0 7 7 0 0 1 14 0Zm-2 5 6 6',
      'remove' => 'm6 6 12 12M18 6 6 18',
      'down' => 'm6 9 6 6 6-6',
      'project' => 'M3 5h7l2 3h9v12H3Z',
      'add' => 'M12 5v14M5 12h14',
      'list' => 'M4 6h1m4 0h11M4 12h1m4 0h11M4 18h1m4 0h11',
      'board' => 'M3 4h7v16H3ZM14 4h7v11h-7Z'
    }.freeze

    def view_template
      return render_synced if controller.sync_fragment?

      main(class: :@page) { render_synced }
    end

    private

      def render_synced
        render Components::Sync::Stream.new(subscription: { channel: 'Sync::BoardChannel' },
                                            heads: controller.sync_heads) do
          card_dashboard(class: :@workspace) do
            render_sidebar
            render_summary
            h1 { searching? ? 'Search results' : VIEWS.fetch(@active_tab) }
            render_layouts
            render_search
            div(class: :@results) do
              render_result_bar
              render_results
              render_pages if !board?
            end
          end
        end
      end

      # What a page answers for itself, beside `rail_label`, `search_label`, `filter_names`,
      # `render_place` and `page_path`: this page with the given query.
      def render_rail_links = nil
      def render_summary = nil
      def location_shown? = true
      def organisation_shown? = true
      def new_card_path = view_context.new_card_path
      def board_label = 'Board'

      def board? = @dashboard_params[:layout] == 'board'
      def searching? = @dashboard_params.key?(:q)
      def assigned_to_me? = @active_tab == 'assigned' && !searching?
      def path(**changes) = page_path(@dashboard_params.merge(changes).compact)

      def icon(name)
        svg(viewBox: '0 0 24 24', width: 17, height: 17, fill: 'none', stroke: 'currentColor',
            stroke_width: 1.75, aria: { hidden: 'true' }) do |s|
          s.path(d: ICONS.fetch(name), stroke_linecap: 'round', stroke_linejoin: 'round')
        end
      end

      def render_sidebar
        details(class: :@rail, id: 'card-views', open: true) do
          summary do
            span { rail_label }
            icon('down')
          end
          nav(class: :@views, aria: { label: 'Card views' }, data: { card_views: true }) do
            render_place
            VIEWS.each do |key, name|
              selected = !searching? && key == @active_tab
              a(href: path(tab: key, q: nil), aria: { current: ('page' if selected) },
                data: { view: key }) do
                icon(key)
                plain name
                small { view_context.number_with_delimiter(@tab_counts.fetch(key)) }
              end
            end
            render_rail_links
          end
        end
      end

      def rail_link(href, icon_name, label, count: nil)
        a(href:) do
          icon(icon_name)
          plain label
          small { view_context.number_with_delimiter(count) } if count
        end
      end

      # Closed to begin with on a narrow screen, where it would push the cards off it (the script).
      def summary_panel(title, &)
        details(class: :@summary, id: 'place-summary', open: true) do
          summary do
            h2 { title }
            icon('down')
          end
          yield
        end
      end

      # Changing the layout keeps the page. Choosing a different view or filter starts at page one.
      def render_layouts
        nav(class: :@layouts, aria: { label: 'Layout' }) do
          layout_link('List', 'list', active: !board?)
          layout_link(board_label, 'board', active: board?, layout: 'board')
        end
      end

      def layout_link(label, icon_name, active:, layout: nil)
        query = @dashboard_params.merge(layout:, page: (@page if @page > 1)).compact
        query.delete(:tab) if params[:tab].blank?
        a(href: page_path(query), aria: { current: ('page' if active) }) do
          icon(icon_name)
          plain label
        end
      end

      def render_result_bar
        div(class: :@meta) do
          span(role: 'status') do
            plain range_label
            plain ' · Open and closed' if searching?
            plain board? ? ' · Latest first in each column' : ' · Latest activity first'
          end
          render_active_filters
          render_import if @imported_at
          if board?
            render_pages
          elsif location_shown? && (@grouped || @cards.load.any?)
            a(href: path(group: (@grouped ? nil : 'project'))) do
              icon('project')
              plain @grouped ? 'Ungroup projects' : 'Group by project'
            end
          end
        end
      end

      # "1–50 of 1,234 cards", or the plain count when everything fits on one page.
      def range_label
        total = view_context.pluralize(view_context.number_with_delimiter(@card_total), 'card')
        return total if @page_count == 1

        first = ((@page - 1) * ::ControllerConcerns::CardTabs::DASHBOARD_PAGE_SIZE) + 1
        "#{first}–#{first + @cards.load.size - 1} of #{total}"
      end

      def render_pages
        return if @page_count == 1

        nav(class: :@pages, aria: { label: 'Pages' }) do
          page_link('Previous', @page - 1, rel: 'prev') if @page > 1
          span(aria: { current: 'page' }) { "Page #{@page} of #{@page_count}" }
          page_link('Next', @page + 1, rel: 'next') if @page < @page_count
        end
      end

      def page_link(label, page, rel:)
        a(href: page_path(@dashboard_params.merge(page: (page if page > 1))),
          rel:) { label }
      end

      def render_search
        search do
          form(action: page_path, method: 'get', class: :@tools) do
            @dashboard_params.slice(:tab, :group, :layout).each do |name, value|
              input(type: 'hidden', name:, value:)
            end
            div(class: :@query) do
              label(for: 'dashboard-search', class: :@hidden) { search_label }
              input(type: 'search', id: 'dashboard-search', name: 'q', value: @dashboard_params[:q],
                    placeholder: search_label, title: 'Title, description or number')
              button(type: 'submit', aria: { label: 'Search' }) { icon('search') }
            end
            details(class: :@picker, id: 'card-filters') do
              summary do
                icon('filter')
                plain filters.empty? ? 'Filters' : "Filters (#{filters.size})"
              end
              div(class: :@fields) do
                render_organisation_filter if filter_names.include?(:organisation_id)
                render_project_filter if filter_names.include?(:project_id)
                label do
                  plain I18n.t('cards.blocked_filter.label')
                  select(name: 'blocked') do
                    Components::Card::Filters::BLOCKED.each do |value, key|
                      selected = value && value == filters[:blocked]
                      option(value: value.to_s, selected:) do
                        I18n.t(key, scope: 'cards.blocked_filter')
                      end
                    end
                  end
                end
                label do
                  input(type: 'checkbox', name: 'children', value: 'hidden',
                        checked: filters.key?(:children))
                  plain I18n.t('cards.child_filter.hide')
                end
                button(type: 'submit') { 'Apply filters' }
              end
            end
            if filters.any? || searching?
              a(href: page_path(@dashboard_params.slice(:layout, :tab, :group))) do
                'Clear filters'
              end
            end
          end
        end
      end

      def filters
        @filters ||= @dashboard_params.slice(*filter_names)
      end

      def render_active_filters
        filters.each_key do |key|
          text = filter_label(key) || 'No longer available'
          label = "Remove filter: #{text}"
          a(href: path(key => nil), data: { remove: key }, aria: { label: }) do
            plain text
            icon('remove')
          end
        end
      end

      def filter_label(key)
        case key.to_sym
        when :organisation_id then selected_organisation&.name
        when :project_id then filters[:project_id] == 'none' ? 'No project' : selected_project&.name
        when :children then 'Children hidden'
        when :blocked
          I18n.t(Components::Card::Filters::BLOCKED.fetch(filters[:blocked]),
                 scope: 'cards.blocked_filter')
        end
      end

      def selected_organisation
        @filter_organisations.find { it.id == filters[:organisation_id] }
      end

      def selected_project
        @filter_organisations.each do |org|
          project = org.projects.find { it.id == filters[:project_id] }
          return project if project
        end
        nil
      end

      # A filter can outlive what it names: access to the organisation is lost, or the project is
      # deleted, while the page is open. Results stay filtered by the old id, which visible_to
      # keeps empty, so the select names the lost target rather than falling back to "All…". Its
      # value is empty, not the old id: the id is no longer offered, and Apply drops the filter.
      def lost_organisation? = filters.key?(:organisation_id) && !selected_organisation

      def lost_project?
        filters.key?(:project_id) && filters[:project_id] != 'none' && !selected_project
      end

      def render_organisation_filter
        label do
          plain 'Organisation'
          select(name: 'organisation_id') do
            option(value: '') { 'All organisations' }
            option(value: '', selected: true) { 'No longer available' } if lost_organisation?
            @filter_organisations.each do |org|
              option(value: org.id, selected: org.id == @dashboard_params[:organisation_id]) do
                org.name
              end
            end
          end
        end
      end

      def render_project_filter
        label do
          plain 'Project'
          selected = @dashboard_params[:project_id]
          select(name: 'project_id') do
            option(value: '') { 'All projects' }
            option(value: 'none', selected: selected == 'none') { 'No project' }
            option(value: '', selected: true) { 'No longer available' } if lost_project?
            @filter_organisations.each do |org|
              next if org.projects.empty?

              optgroup(label: org.name) do
                org.projects.sort_by(&:name).each do |project|
                  option(value: project.id, selected: selected == project.id) { project.name }
                end
              end
            end
          end
        end
      end

      def render_import
        details do
          summary do
            plain 'Local changes only · Imported '
            time(datetime: @imported_at.iso8601) { @imported_at.strftime('%-d %b %Y, %H:%M %Z') }
          end
          p do
            if Dataset.disposable?
              'Changes stay in Codaset. A full reset discards your edits and any cards you create.'
            else
              'Changes are saved in Codaset and are not sent to GitHub or Shortcut.'
            end
          end
        end
      end

      def render_results
        return render_empty if @cards.empty?
        return render_board if board?
        return render_rows(@cards) if !@grouped

        @cards.group_by(&:project).each do |project, cards|
          label = project ? "#{project.name} · #{cards.first.organisation.name}" : 'No project'
          details(class: :@group, id: "project-#{project&.id || 'none'}", open: true) do
            summary { "#{label} (#{cards.size})" }
            render_rows(cards, grouped: project.present?)
          end
        end
      end

      def render_empty
        # A first result arriving live brings only markup, not the assignee stylesheet.
        render Components::Card::Person.new if !(assigned_to_me? || controller.sync_fragment?)

        div(class: :@empty) do
          h2 { 'No matching cards' }
          if lost_project? || lost_organisation?
            p { 'The selected organisation or project is no longer available.' }
          end
          if filters.any? || searching?
            a(href: page_path(@dashboard_params.slice(:tab, :group, :layout))) do
              'Show this view without filters'
            end
          elsif @active_tab != 'open'
            a(href: path(tab: 'open')) { 'View all open cards' }
          else
            a(href: new_card_path) { 'Create a card' }
          end
        end
      end

      def render_rows(cards, grouped: !location_shown?)
        ul(class: :@rows, role: 'list', data: { grouped:, mine: assigned_to_me? }) do
          cards.each do |card|
            li(class: :@row, id: view_context.dom_id(card)) do
              render_identity(card)
              div(class: :@subject) { render_subject(card) }
              render_location(card) if !grouped
              render_state(card)
              render_assignee(card)
              render_updated(card)
            end
          end
        end
      end

      # Group this page, not the whole account. A final status and a closed card are different:
      # the category comes from the status, and the row still says whether the card is closed.
      def render_board
        groups = @cards.group_by(&:status_category)
        categories = ::Status.categories.keys & groups.keys
        if categories.many?
          nav(class: :@jump, aria: { label: 'Jump to a column' }) do
            categories.each do |category|
              a(href: "#category-#{category}") { ::Status.human_category(category) }
            end
          end
        end
        div(class: :@board, id: 'dashboard-board', data: { sync_scroll: true }) do
          categories.each { |category| render_column(category, groups.fetch(category)) }
        end
      end

      def render_column(category, cards)
        heading = "heading-#{category}"
        section(id: "category-#{category}", tabindex: -1, aria: { labelledby: heading },
                data: { sync_scroll: true }) do
          h2(id: heading) do
            span { ::Status.human_category(category) }
            small { cards.size.to_s }
          end
          ul(role: 'list') do
            cards.each do |card|
              li(id: view_context.dom_id(card)) do
                div(class: :@line) do
                  render_identity(card)
                  render_location(card) if location_shown?
                  render_assignee(card)
                end
                div(class: :@subject) { render_subject(card) }
                div(class: :@line) do
                  render_state(card)
                  render_updated(card)
                end
              end
            end
          end
        end
      end

      def render_identity(card)
        span(class: :@identity) do
          type = card.type.capitalize
          span(data: { type: card.type }, role: 'img', aria: { label: type }, title: type)
          number = card.number
          plain number if number
        end
      end

      def render_subject(card)
        a(class: :@title, href: view_context.card_path(card)) { card.title }
        render Components::Card::BlockedBadge.new(card)
        render Components::Card::ParentLink.new(card) if card.parent
        render_source(card.source) if card.source
      end

      def render_location(card)
        org = card.organisation
        span(class: :@location) do
          if card.project
            a(href: view_context.organisation_project_path(org, card.project)) { card.project.name }
          elsif !@grouped || board?
            plain 'No project'
          end
          small { a(href: view_context.organisation_path(org)) { org.name } } if organisation_shown?
        end
      end

      def render_state(card)
        span(class: :@state, data: { colour: card.status_colour }) do
          plain card.status_label
          plain ' · Closed' if card.closed?
          small { card.workflow_name }
        end
      end

      def render_assignee(card)
        return if assigned_to_me?

        render Components::Card::Person.new(user: card.assignee, compact: true)
      end

      def render_updated(card)
        stamp = card.activity_at
        time(datetime: stamp.iso8601, title: stamp.to_fs(:long)) do
          stamp.strftime(stamp.year == Date.current.year ? '%-d %b' : '%b %Y')
        end
      end

      def render_source(source)
        icon = if source.provider == 'github'
                 'M12 2a10 10 0 1 0 .01 0M12 10a2 2 0 1 0 .01 0'
               else
                 'M3 4h10l3 3-9 9-4-4 6-6M21 20H11l-3-3 9-9 4 4-6 6'
               end
        a(href: source.url, class: :@source, target: '_blank', rel: 'noopener noreferrer',
          aria: { label: "Open #{source.reference} on #{source.provider_label} (new tab)" }) do
          svg(width: 16, height: 16, viewBox: '0 0 24 24', aria: { hidden: 'true' }) do |s|
            s.path(d: icon, stroke: 'currentColor', stroke_width: 2, fill: 'none')
          end
          span { source.reference }
        end
      end
  end
end
