# frozen_string_literal: true

module Components
  class Pipeline::Resource::Form < Application
    include Phlex::Rails::Helpers::FormWith

    prop :organisation, ::Organisation, :positional
    prop :project, ::Project, :positional
    prop :pipeline, ::Pipeline, :positional

    def view_template
      form_with model: [@organisation, @project, @pipeline] do |form|
        if @pipeline.errors.any?
          ul do
            @pipeline.errors.full_messages.each { |msg| li { msg } }
          end
        end

        form.label :name
        form.text_field :name, required: true, autofocus: true, placeholder: 'dev'

        form.label :position
        # A plain number rather than drag-to-reorder. Positions are renumbered on save, so two
        # pipelines briefly sharing one is fine; reads order by [position, id] so "next" stays
        # deterministic while that is true.
        form.number_field :position, required: true, min: 1, step: 1

        hr

        form.submit
      end
    end
  end
end
