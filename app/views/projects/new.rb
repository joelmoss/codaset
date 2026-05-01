# frozen_string_literal: true

module Views
  class Projects::New < Application
    include Phlex::Rails::Helpers::FormWith

    controller_variable :organisation, :project

    def view_template
      main do
        h1 { "Create your first project in #{@organisation.name}" }

        form_with model: [@organisation, @project] do |form|
          if @project.errors.any?
            ul do
              @project.errors.full_messages.each { |msg| li { msg } }
            end
          end

          form.label :name
          form.text_field :name, required: true, autofocus: true, placeholder: 'Apollo'

          hr

          form.submit 'Create project'
        end
      end
    end
  end
end
