# frozen_string_literal: true

module Views
  class Cards::Index < Application
    controller_variable :pipeline, :pipelines, :kanban_columns, :project, :projects

    def view_template
      # A refetch asks for the live region alone: no chrome, no nav, no layout (the controller
      # swaps in Views::Layouts::Bare). Same method renders it either way, so what the client
      # morphs in is by construction what a full page load would have shown.
      return render_board if controller.sync_fragment?

      main(data: { board_page: true }) do
        header { h1 { "#{@project.name} — #{@pipeline&.name || 'no pipelines'}" } }

        render_pipeline_nav
        render_project_filter
        render_board
      end
    end

    private

      # Every board link carries the project, because the board has no meaning without one.
      def board_path(**overrides)
        cards_path(project_id: @project.id, pipeline_id: @pipeline&.id, **overrides)
      end

      # Keyed on id rather than name: renaming a pipeline relabels this nav, it does not move
      # cards to a different board.
      def render_pipeline_nav
        if @pipelines.empty?
          p { 'This project has no pipelines. Cards in it can only sit in triage.' }
          return
        end

        nav(aria: { label: 'Pipeline' }) do
          @pipelines.each do |pipeline|
            current = pipeline.id == @pipeline&.id ? 'page' : nil
            a(href: board_path(pipeline_id: pipeline.id), aria: { current: }) { pipeline.name }
          end
        end
      end

      # Links rather than a <select>, to match the pipeline nav above it and because it needs no
      # JavaScript to navigate. No "All projects": a board is one project's workflow, so there is
      # no set of columns an unscoped board could draw.
      #
      # Switching project drops `pipeline_id` — the ids belong to the project being left.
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
          render Components::Kanban::Board.new(pipeline: @pipeline, columns: @kanban_columns)
        end
      end
  end
end
