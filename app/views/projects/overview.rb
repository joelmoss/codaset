# frozen_string_literal: true

module Views
  # A project's Overview (ADR 0004): all its open cards in five columns, one per category, whatever
  # workflow each is on. The category is how Codaset understands a status whatever it is called,
  # so this is the one view that reads across a project's workflows. Read-only; each card names its
  # status and, when the project uses more than one, its workflow.
  class Projects::Overview < Application
    controller_variable :organisation, :project, :overview, :workflows, :workflow_names
    controller_variable :card_filters

    def view_template
      return render_synced if controller.sync_fragment?

      main(class: :@page) { render_synced }
    end

    private

      def render_synced
        render Components::Sync::Stream.new(
          subscription: { channel: 'Sync::BoardChannel' },
          heads: controller.sync_heads
        ) do
          render_header
          render_switcher
          div(id: "overview-#{@project.id}", class: :@columns) do
            @overview.each { |category, cards| render_column(category, cards) }
          end
        end
      end

      # Inside the synced region, because it names the project: a rename signals the open Overview,
      # and a heading left outside the refetched fragment would keep the old name until a reload.
      def render_header
        header(class: :@header) do
          h1 { "#{@project.name} — Overview" }
          a(href: view_context.edit_organisation_project_path(@organisation, @project)) do
            'Workflows'
          end
          render Components::Card::Filters.new(@card_filters,
                                               path: ->(filter) { overview_path(**filter) })
        end
      end

      def overview_path(**)
        view_context.overview_organisation_project_path(@organisation, @project, **)
      end

      # In the synced region for the same reason as the board's: the project's workflows can change
      # while the Overview is open, and the refetch after that write is how it hears.
      def render_switcher
        nav(class: :@switcher, aria: { label: 'Board' }) do
          ul(class: :@tabs) do
            @workflows.each do |workflow|
              li do
                href = view_context.cards_path(project_id: @project.id, workflow_id: workflow.id,
                                               **@card_filters)
                a(href:, class: :@tab) { workflow.name }
              end
            end
            li do
              a(class: :@tab, aria: { current: 'page' }, href: overview_path(**@card_filters)) do
                'Overview'
              end
            end
          end
        end
      end

      def render_column(category, cards)
        section(id: "overview-#{category}", class: :@column, data: { category: }) do
          h2(class: :@column_title) do
            span(class: :@swatch, data: { colour: Status::DEFAULT_COLOURS.fetch(category.to_sym) },
                 aria: { hidden: 'true' })
            plain Status.human_category(category)
            span(class: :@count) { cards.size.to_s }
          end
          if cards.empty?
            p(class: :@empty) { 'Nothing here.' }
          else
            div(class: :@cards) { cards.each { render_card(it) } }
          end
        end
      end

      def render_card(card)
        article(id: "overview-card-#{card.id}", class: :@card) do
          a(href: view_context.card_path(card), class: :@card_title) { card.title }
          render Components::Card::Number.new(card)
          render Components::Card::ParentLink.new(card)
          render Components::Card::BlockedBadge.new(card)
          div(class: :@card_meta) do
            span(class: :@badge, data: { colour: card.status_colour }) { card.status_label }
            span(class: :@workflow) { @workflow_names[card.current_state] } if @workflows.many?
          end
        end
      end
  end
end
