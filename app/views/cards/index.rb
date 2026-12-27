# frozen_string_literal: true

module Views
  # A board: one workflow, for one project or across every project in the organisation that uses
  # it (ADR 0004). The switcher moves between the project's workflows, its cards by category, and
  # the organisation-wide board of the workflow on screen; the organisation-wide board's switcher
  # lists the projects using the workflow, each linking to that project's board of it.
  class Cards::Index < Application
    controller_variable :workflow, :kanban_columns, :rules
    controller_variable project: { allow_undefined: true }, projects: { allow_undefined: true },
                        workflows: { allow_undefined: true },
                        board_projects: { allow_undefined: true },
                        organisation_wide: { allow_undefined: true }
    controller_variable :card_filters

    def view_template
      # A refetch asks for the live region alone: no chrome, no nav, no layout (the controller
      # swaps in Views::Layouts::Bare). Same method renders it either way, so what the client
      # morphs in is by construction what a full page load would have shown.
      return render_board if controller.sync_fragment?

      main(data: { board_page: true }) do
        render_board
        # A drop answers with its undo bar, which needs its stylesheet and script on the page.
        render Components::Card::UndoBar.new
      end
    end

    private

      # Inside the synced region with the rest, because it names the workflow on screen, and a board
      # opened without `workflow_id` is the project's default: when somebody changes that, the
      # refetch resolves to the new one, and a header left outside would go on naming the old
      # workflow over the new one's columns, with "Edit workflow" opening the wrong one.
      def render_header
        header(class: :@header) do
          h1 { title }
          a(href: view_context.workflow_path(@workflow), class: :@edit_workflow) { 'Edit workflow' }
          # Names this board, which `/cards` alone does not: the session's last board may have
          # changed in another tab.
          here = @organisation_wide ? { across: 'organisation' } : { project_id: @project.id }
          path = ->(filter) { view_context.cards_path(workflow_id: @workflow.id, **here, **filter) }
          render Components::Card::Filters.new(@card_filters, path:)
        end
      end

      def title
        return "#{@workflow.name} — every project" if @organisation_wide

        "#{@project.name} — #{@workflow.name}"
      end

      # Links rather than a <select>, because it needs no JavaScript to navigate. No "All
      # projects": a board is one project's workflow, so there is no set of columns an unscoped
      # board could draw. The organisation-wide board of a workflow is in the switcher below.
      def render_project_filter
        return if @projects.one?

        nav(class: :@projects, aria: { label: 'Project' }) do
          @projects.each do |project|
            current = project.id == @project.id ? 'page' : nil
            a(href: board_path(project_id: project.id), aria: { current: }) do
              project.name
            end
          end
        end
      end

      # Every link to another board keeps the filter.
      def board_path(**) = view_context.cards_path(**, **@card_filters)

      # Inside the synced region, because it renders from the project's workflows and its default
      # (or, organisation-wide, from the projects using the workflow), which another person can
      # change with the board open. Their write signals the board, and the refetch is all this page
      # hears of it. No client state to lose in a morph: links only, matched by their hrefs.
      def render_switcher
        nav(class: :@switcher, aria: { label: 'Board' }) do
          @organisation_wide ? render_organisation_switcher : render_project_switcher
        end
      end

      # The project's workflows, one board each, then its page by category, then this workflow
      # across every project.
      def render_project_switcher
        ul(class: :@tabs) do
          @workflows.each do |workflow|
            li do
              current = workflow.id == @workflow.id ? 'page' : nil
              a(href: board_path(project_id: @project.id, workflow_id: workflow.id),
                class: :@tab, aria: { current: }) do
                plain workflow.name
                if workflow.id == @project.default_workflow_id
                  span(class: :@default_tag) do
                    'Default'
                  end
                end
              end
            end
          end
          # The project's page gathers its cards from all its workflows by category. On one workflow
          # that is this board again with its statuses merged, so it is only offered when there is
          # more than one to gather.
          if @workflows.size > 1
            li do
              href = view_context.organisation_project_path(
                @project.organisation_id, @project, layout: 'board', **@card_filters
              )
              a(href:, class: :@tab) { 'By category' }
            end
          end
        end
        a(href: board_path(workflow_id: @workflow.id, across: 'organisation'),
          class: :@across) { "#{@workflow.name} in every project →" }
      end

      def render_organisation_switcher
        span(class: :@switcher_label) { 'Projects using it' }
        ul(class: :@tabs) do
          @board_projects.each do |project|
            li do
              a(href: board_path(project_id: project.id, workflow_id: @workflow.id),
                class: :@tab) { project.name }
            end
          end
        end
      end

      def render_board
        render Components::Sync::Stream.new(
          subscription: { channel: 'Sync::BoardChannel' },
          heads: controller.sync_heads
        ) do
          render_header
          # In here only to keep its place between the header and the switcher; a morph of plain
          # links loses no client state.
          render_project_filter if !@organisation_wide
          render_switcher
          render Components::Kanban::Board.new(workflow: @workflow, columns: @kanban_columns,
                                               rules: @rules,
                                               organisation_wide: @organisation_wide == true)
        end
      end
  end
end
