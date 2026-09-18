# frozen_string_literal: true

module Views
  class Pipelines::Edit < Application
    controller_variable :organisation, :project, :pipeline

    def view_template
      main do
        h1 { "Edit #{@pipeline.name}" }

        section do
          render Components::Pipeline::Resource::Form.new(@organisation, @project, @pipeline)
        end

        section(class: :@danger) do
          h2 { 'Delete' }
          p { deletion_warning }
          render Components::ConfirmDelete.new([@organisation, @project, @pipeline],
                                               label: 'Delete pipeline')
        end
      end
    end

    private

      # The card count is the part worth saying out loud: deleting moves them, and the user is the
      # one who has to know where they went.
      def deletion_warning
        count = @pipeline.card_count
        if count.zero?
          return 'This pipeline is empty. Deleting it takes it off the board and out of the ' \
                 'card form.'
        end

        "Deleting this moves #{card_label(count)} back to triage, then retires the pipeline. " \
          'Its name stays readable in every card history that passed through it.'
      end

      def card_label(count) = count == 1 ? '1 card' : "#{count} cards"
  end
end
