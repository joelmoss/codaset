# frozen_string_literal: true

module Components
  # How the cards of several projects or organisations stand: each one's open cards by category, who
  # has them and when it last changed. The most recently active come first, and any past `shown`
  # are behind "more".
  class CardSummary < Application
    PEOPLE = 4

    prop :records, _Array(::ApplicationRecord)
    # Every card of theirs the viewer may see, and the column naming whose each is.
    prop :cards, ::ActiveRecord::Relation
    prop :by, _Union(:project_id, :organisation_id)
    # Where each goes, and the few words under its name, which are a project's code or a count.
    prop :path, Proc
    prop :note, Proc
    prop :shown, _Nilable(Integer), default: nil

    def view_template
      # The first assignee arriving live brings only markup, not the avatar's stylesheet.
      render Card::Person.new
      return if @records.empty?

      rows = ranked
      shown = @shown || rows.size
      render_rows(rows.first(shown))
      rest = rows.drop(shown)
      return if rest.empty?

      details(class: :@more, id: 'more-rows') do
        summary { "#{rest.size} more" }
        render_rows(rest)
      end
    end

    private

      def ranked
        quiet, active = @records.partition { latest[it.id].nil? }
        active.sort_by { latest[it.id] }.reverse + quiet
      end

      def render_rows(records)
        ul(class: :@base, role: 'list') { records.each { render_row(it) } }
      end

      def render_row(record)
        parts = ::Status.categories.filter_map do |name, value|
          total = counts[[record.id, value]]
          [name, total] if total
        end
        total = parts.sum(&:last)
        li do
          div(class: :@name) do
            a(href: @path.call(record)) { record.name }
            small(data: { code: @by == :project_id }) { @note.call(record) }
          end
          div(class: :@spread) do
            render_bar(parts, total)
            render_legend(parts)
          end
          render_people(people.fetch(record.id, []))
          span(class: :@total) do
            strong { view_context.number_with_delimiter(total) }
            plain ' open'
          end
          render_latest(latest[record.id])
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
      def open_cards = @cards.unclosed

      # Open cards per record and category.
      def counts
        @counts ||= open_cards.at_current_status
                              .group(::Card.arel_table[@by], 'statuses.category').count
      end

      def latest = @latest ||= @cards.group(@by).maximum(:activity_at)

      # Whoever has each one's open cards, those with the most first.
      def people
        @people ||= begin
          totals = open_cards.where.not(assignee_id: nil).group(@by, :assignee_id).count
          users = ::User.where(id: totals.keys.map(&:last)).index_by(&:id)
          totals.sort_by { |(_, user_id), total| [-total, user_id] }
                .group_by { |(record_id, _), _| record_id }
                .transform_values { |rows| rows.map { |(_, user_id), _| users.fetch(user_id) } }
        end
      end
  end
end
