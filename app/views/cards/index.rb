# frozen_string_literal: true

module Views
  class Cards::Index < Application
    controller_variable :workflow, :kanban_columns, :rules, :project, :projects

    def view_template
      # A refetch asks for the live region alone: no chrome, no nav, no layout (the controller
      # swaps in Views::Layouts::Bare). Same method renders it either way, so what the client
      # morphs in is by construction what a full page load would have shown.
      return render_board if controller.sync_fragment?

      main(data: { board_page: true }) do
        header(class: :@header) do
          h1 { "#{@project.name} — #{@workflow.name}" }
          a(href: workflow_path(@workflow), class: :@edit_workflow) { 'Edit workflow' }
        end

        render_project_filter
        render_board
      end
    end

    private

      # Links rather than a <select>, because it needs no JavaScript to navigate. No "All
      # projects": a board is one project's workflow, so there is no set of columns an unscoped
      # board could draw.
      def render_project_filter
        return if @projects.one?

        nav(class: :@projects, aria: { label: 'Project' }) do
          @projects.each do |project|
            current = project.id == @project.id ? 'page' : nil
            a(href: cards_path(project_id: project.id), aria: { current: }) { project.name }
          end
        end
      end

      def render_board
        render Components::Sync::Stream.new(
          subscription: { channel: 'Sync::BoardChannel' },
          heads: controller.sync_heads
        ) do
          render Components::Kanban::Board.new(workflow: @workflow, columns: @kanban_columns,
                                               rules: @rules)
        end
      end
  end
end
