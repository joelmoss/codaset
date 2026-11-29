# frozen_string_literal: true

module Views
  # A new organisation is named, and picks the workflow it starts on from the template gallery,
  # Team kanban preselected (ADR 0004). It starts on a linked copy of the template, so the
  # template's improvements are offered to it.
  class Organisations::New < Application
    include Phlex::Rails::Helpers::FormWith

    controller_variable resource: :organisation

    def view_template
      main do
        h1 { 'Create your organisation' }
        p { 'Organisations group your projects and people. Pick a name to get started.' }

        form_with model: @organisation do |form|
          if @organisation.errors.any?
            ul do
              @organisation.errors.full_messages.each { |msg| li { msg } }
            end
          end

          form.label :name
          form.text_field :name, required: true, autofocus: true, placeholder: 'Acme Inc.'

          render_templates

          hr

          form.submit 'Create organisation'
        end
      end
    end

    private

      def render_templates
        fieldset(class: :@templates) do
          legend { 'Start with a workflow' }
          p(class: :@hint) { 'You can change anything about it later, or add others.' }
          render Components::Workflow::Gallery.new(
            name: 'organisation[starting_template]', label: 'Start with a workflow',
            checked: @organisation.starting_template.presence || 'team_kanban',
            options: ::Workflow::Template::ALL.values.map do |template|
              [template.key.to_s, template.workflow, template.blurb]
            end
          )
        end
      end
  end
end
