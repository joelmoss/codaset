# frozen_string_literal: true

module Components
  # Where a set of cards lands when they change workflow (Workflow::Switch): one row per status
  # they are in, its count, and the status each lands in. The prototype's template-gallery mapping
  # table. Shared by removing a workflow from a project and archiving one, and by an update offered
  # to a linked copy (Workflow::Update), whose columns are the copy now and after the update.
  class Workflow::SwitchPreview < Application
    prop :plan, _Interface(:rows)
    prop :from, ::Workflow
    prop :to, ::Workflow
    prop :from_label, _Nilable(String), default: nil
    prop :to_label, _Nilable(String), default: nil

    def view_template
      rows = @plan.rows
      section(class: :@base, aria: { label: 'Where the cards go' }) do
        if rows.empty?
          p(class: :@empty) { "No cards are on #{@from.name}, so nothing moves." }
          return
        end

        count = rows.sum(&:count)
        h2(class: :@title) { "Where #{count == 1 ? 'its card goes' : "its #{count} cards go"}" }
        table(class: :@table) do
          thead do
            tr do
              th(scope: 'col') { @from_label || @from.name }
              th(scope: 'col') { span(class: :@visually_hidden) { 'to' } }
              th(scope: 'col') { @to_label || @to.name }
              th(scope: 'col', class: :@count) { 'Cards' }
            end
          end
          tbody { rows.each { render_row(it) } }
        end
      end
    end

    private

      def render_row(row)
        tr do
          td { status_label(row.from) }
          td(class: :@arrow, aria: { hidden: 'true' }) { '→' }
          td { status_label(row.to) }
          td(class: :@count) { row.count.to_s }
        end
      end

      def status_label(status)
        span(class: :@status) do
          span(class: :@dot, data: { colour: status.colour }, aria: { hidden: 'true' })
          plain status.label
        end
      end
  end
end
