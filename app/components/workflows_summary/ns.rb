# frozen_string_literal: true

module Components
  # How a project's workflows stand: the open cards in each status, in board order. Each count
  # opens the board at its column.
  class WorkflowsSummary < Application
    prop :project, ::Project
    prop :workflows, _Array(::Workflow)

    def view_template
      @workflows.each do |workflow|
        section(class: :@base, aria: { labelledby: "summary-#{workflow.id}" }) do
          div(class: :@head) do
            h3(id: "summary-#{workflow.id}") { workflow.name }
            a(href: board_path(workflow),
              aria: { label: "Open the #{workflow.name} board" }) { 'Open board' }
          end
          ol(role: 'list') { statuses.fetch(workflow.id, []).each { render_status(workflow, it) } }
        end
      end
    end

    private

      def render_status(workflow, status)
        total = counts.fetch(status.id, 0)
        li(data: { colour: status.colour, empty: total.zero? }) do
          a(href: board_path(workflow, anchor: "column-#{status.id}")) do
            strong { view_context.number_with_delimiter(total) }
            whitespace
            span { status.label }
          end
        end
      end

      def board_path(workflow, **)
        view_context.cards_path(project_id: @project.id, workflow_id: workflow.id, **)
      end

      def statuses
        @statuses ||= ::Status.active.where(workflow: @workflows).in_board_order.includes(:stage)
                              .group_by(&:workflow_id)
      end

      def counts
        @counts ||= @project.cards.unclosed.at_current_status.group('statuses.id').count
      end
  end
end
