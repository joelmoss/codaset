# frozen_string_literal: true

module Components
  # How an organisation's projects stand: each one's open cards by category, who has them and when
  # it last changed. The most recently active come first, and the rest are behind "more".
  class ProjectsSummary < Application
    SHOWN = 5
    PEOPLE = 4

    prop :organisation, ::Organisation
    prop :projects, _Array(::Project)

    def view_template
      rows = ranked
      render_rows(rows.first(SHOWN))
      rest = rows.drop(SHOWN)
      return if rest.empty?

      details(class: :@more, id: 'more-projects') do
        summary { "#{rest.size} more" }
        render_rows(rest)
      end
    end

    private

      def ranked
        quiet, active = @projects.partition { latest[it.id].nil? }
        active.sort_by { latest[it.id] }.reverse + quiet
      end

      def render_rows(projects)
        ul(class: :@base, role: 'list') { projects.each { render_project(it) } }
      end

      def render_project(project)
        parts = ::Status.categories.filter_map do |name, value|
          total = counts[[project.id, value]]
          [name, total] if total
        end
        total = parts.sum(&:last)
        li do
          div(class: :@name) do
            a(href: view_context.organisation_project_path(@organisation, project)) { project.name }
            small { project.code }
          end
          div(class: :@spread) do
            render_bar(parts, total)
            render_legend(parts)
          end
          render_people(people.fetch(project.id, []))
          span(class: :@total) do
            strong { view_context.number_with_delimiter(total) }
            plain ' open'
          end
          render_latest(latest[project.id])
        end
      end

      # SVG, because the content security policy refuses inline widths.
      def render_bar(parts, total)
        svg(viewBox: '0 0 100 8', preserveAspectRatio: 'none', aria: { hidden: 'true' }) do |s|
          at = 0.0
          parts.each do |category, amount|
            width = amount * 100.0 / total
            s.rect(x: at.round(2), y: 0, width: [width - 0.4, 0.4].max.round(2), height: 8,
                   data: { colour: colour(category) })
            at += width
          end
        end
      end

      def render_legend(parts)
        small(class: :@legend) do
          next plain('No open cards') if parts.empty?

          parts.each do |category, amount|
            span(data: { colour: colour(category) }) do
              "#{::Status.human_category(category)} #{view_context.number_with_delimiter(amount)}"
            end
          end
        end
      end

      def render_people(users)
        span(class: :@people) do
          users.first(PEOPLE).each { render Card::Person.new(user: it, compact: true) }
          small { "+#{users.size - PEOPLE}" } if users.size > PEOPLE
        end
      end

      def render_latest(stamp)
        return span if !stamp

        time(datetime: stamp.iso8601, title: stamp.to_fs(:long)) do
          stamp.strftime(stamp.year == Date.current.year ? '%-d %b' : '%b %Y')
        end
      end

      def colour(category) = ::Status::DEFAULT_COLOURS.fetch(category.to_sym)
      def open_cards = @organisation.cards.unclosed

      # Open cards per project and category.
      def counts
        @counts ||= open_cards.at_current_status.group('cards.project_id',
                                                       'statuses.category').count
      end

      def latest = @latest ||= @organisation.cards.group(:project_id).maximum(:activity_at)

      # Whoever has a project's open cards, those with the most first.
      def people
        @people ||= begin
          totals = open_cards.where.not(assignee_id: nil).group(:project_id, :assignee_id).count
          users = ::User.where(id: totals.keys.map(&:last)).index_by(&:id)
          totals.sort_by { |(_, user_id), total| [-total, user_id] }
                .group_by { |(project_id, _), _| project_id }
                .transform_values { |rows| rows.map { |(_, user_id), _| users.fetch(user_id) } }
        end
      end
  end
end
