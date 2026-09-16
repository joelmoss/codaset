# frozen_string_literal: true

module Views
  class Pipelines::Index < Application
    controller_variable :organisation, :project, :pipelines

    def view_template
      main do
        h1 { "Workflow for #{@project.name}" }

        p do
          plain <<~TEXT
            Cards move through these in order. Every card in this project can enter any of them —
            the lanes within each (todo, doing, paused, done) are fixed.
          TEXT
        end

        render_pipelines

        a(href: new_organisation_project_pipeline_path(@organisation, @project)) do
          'Add a pipeline'
        end
      end
    end

    private

      # One grouped count for the whole list rather than a COUNT per row — see Pipeline.
      def counts = @counts ||= ::Pipeline.card_counts_for(@pipelines.map(&:id))

      def render_pipelines
        if @pipelines.empty?
          p { 'No pipelines yet. Cards in this project can only sit in triage.' }
          return
        end

        ol do
          @pipelines.each { |pipeline| render_pipeline(pipeline) }
        end
      end

      def render_pipeline(pipeline)
        li do
          a(href: edit_organisation_project_pipeline_path(@organisation, @project, pipeline)) do
            pipeline.name
          end
          span(class: :@count) { card_label(counts.fetch(pipeline.id, 0)) }
        end
      end

      def card_label(count) = count == 1 ? '1 card' : "#{count} cards"
  end
end
