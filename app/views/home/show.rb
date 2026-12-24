# frozen_string_literal: true

module Views
  class Home::Show < Application
    controller_variable :cards, :active_tab, :tab_counts, :grouped, :imported_at
    controller_variable :dashboard_params, :filter_organisations, :card_total, :page, :page_count

    def view_template
      return render_synced if controller.sync_fragment?

      main(class: :@base) do
        header(class: :@bar) do
          h1 { 'Your cards' }
          nav(class: :@layouts, aria: { label: 'Layout' }) do
            layout_link('List', active: !board?)
            layout_link('Board', active: board?, layout: 'board')
          end
          render_import if @imported_at
        end
        render_synced
      end
    end

    private

      def render_synced
        render Components::Sync::Stream.new(subscription: { channel: 'Sync::BoardChannel' },
                                            heads: controller.sync_heads) do
          render_filters
          render Components::Card::Tabs.new(@cards, active: @active_tab, counts: @tab_counts,
                                                    dashboard: @dashboard_params) do
            render_result_bar
            render_results
            render_pages
          end
        end
      end

      def render_result_bar
        div(class: :@bar) do
          span(role: 'status') do
            plain 'Search · Open and closed · ' if @dashboard_params[:q]
            plain range_label
            plain ' · Latest activity first'
          end
          if !board?
            group = 'project' if !@grouped
            a(href: view_context.root_path(@dashboard_params.merge(group:))) do
              @grouped ? 'Ungroup projects' : 'Group by project'
            end
          end
        end
      end

      def board? = params[:layout] == 'board'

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
        a(href: view_context.root_path(@dashboard_params.merge(page: (page if page > 1))),
          rel:) { label }
      end

      def grouped_list? = @grouped && !board?

      def layout_link(label, active:, layout: nil)
        query = view_context.request.query_parameters.except('page')
                            .merge('layout' => layout).compact
        a(href: view_context.root_path(params: query), aria: { current: ('page' if active) }) do
          label
        end
      end

      def render_filters
        search do
          form(action: view_context.root_path, method: 'get', class: :@filters) do
            @dashboard_params.slice(:group, :layout).each do |name, value|
              input(type: 'hidden', name:, value:)
            end
            label do
              plain 'Search all cards'
              input(type: 'search', name: 'q', value: @dashboard_params[:q],
                    placeholder: 'Title, description or number')
            end
            render_scope_filters
            label(class: :@view) do
              plain @dashboard_params[:q] ? 'View when search is empty' : 'View'
              select(name: 'tab') do
                ::Card::DashboardQuery::VIEWS.each do |id, name|
                  option(value: id, selected: id == @active_tab) { "#{name} (#{@tab_counts[id]})" }
                end
              end
            end
            label do
              plain I18n.t('cards.blocked_filter.label')
              select(name: 'blocked') do
                Components::Card::Filters::BLOCKED.each do |value, key|
                  selected = value && value == @dashboard_params[:blocked]
                  option(value: value.to_s, selected:) do
                    I18n.t(key, scope: 'cards.blocked_filter')
                  end
                end
              end
            end
            label(class: :@check) do
              input(type: 'checkbox', name: 'children', value: 'hidden',
                    checked: @dashboard_params.key?(:children))
              plain I18n.t('cards.child_filter.hide')
            end
            button(type: 'submit') { 'Apply' }
            if @dashboard_params.slice(:q, :organisation_id, :project_id, :children, :blocked).any?
              a(href: view_context.root_path(@dashboard_params.slice(:tab, :group, :layout))) do
                'Clear filters'
              end
            end
          end
        end
      end

      # A filter can outlive what it names: access to the organisation is lost, or the project is
      # deleted, while the page is open. Results stay filtered by the old id, which visible_to
      # keeps empty, so the select names the lost target rather than falling back to "All…". Its
      # value is empty, not the old id: the id is no longer offered, and Apply drops the filter.
      def lost_organisation?
        id = @dashboard_params[:organisation_id]
        id.present? && @filter_organisations.none? { it.id == id }
      end

      def lost_project?
        id = @dashboard_params[:project_id]
        return false if id.blank? || id == 'none'

        @filter_organisations.none? { |org| org.projects.any? { it.id == id } }
      end

      def render_scope_filters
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
        if @cards.empty? && (lost_organisation? || lost_project?)
          return p do
            'No matching cards. The selected organisation or project is no longer available. ' \
              'Clear filters.'
          end
        end
        return p { 'No matching cards. Clear filters or try another view.' } if @cards.empty?
        return render_board if board?
        return render_list(@cards) if !@grouped

        @cards.group_by(&:project).each do |project, cards|
          label = project ? "#{project.name} · #{cards.first.organisation.name}" : 'No project'
          details(open: true, class: :@group) do
            summary { "#{label} (#{cards.size})" }
            render_list(cards)
          end
        end
      end

      def render_board
        groups = @cards.group_by(&:status_category)
        div(class: :@board) do
          Status.categories.each_key do |category|
            cards = groups.fetch(category, [])
            section(aria: { labelledby: "category-#{category}" }) do
              h2(id: "category-#{category}") do
                span { Status.human_category(category) }
                small { cards.size.to_s }
              end
              render_list(cards) if cards.any?
            end
          end
        end
      end

      def render_list(cards)
        ul(role: 'list', class: :@list) do
          cards.each do |card|
            li(class: :@row) do
              div do
                a(href: view_context.card_path(card), class: :@title) { card.title }
                render Components::Card::Number.new(card)
                render Components::Card::ParentLink.new(card)
                render Components::Card::BlockedBadge.new(card)
                render_source(card.source) if card.source
              end
              render_location(card) if !grouped_list? || !card.project
              div do
                plain card.status_label
                plain ' · Closed' if card.closed?
                small { card.workflow_name }
              end
              div(class: :@activity) do
                time(datetime: card.activity_at.iso8601, title: card.activity_at.to_fs(:long)) do
                  "#{view_context.time_ago_in_words(card.activity_at)} ago"
                end
                if @active_tab != 'assigned' || @dashboard_params[:q]
                  small { card.assignee&.email_address || 'Unassigned' }
                end
              end
            end
          end
        end
      end

      def render_location(card)
        div(class: :@location) do
          if card.project
            a(href: view_context.organisation_project_path(card.organisation, card.project)) do
              card.project.name
            end
          elsif !grouped_list?
            plain 'No project'
          end
          small do
            a(href: view_context.organisation_path(card.organisation)) { card.organisation.name }
          end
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
