# frozen_string_literal: true

module Views
  class Projects::Edit < Application
    include Phlex::Rails::Helpers::FormWith

    controller_variable :organisation, :project

    def view_template
      main do
        h1 { 'Manage project' }

        section do
          h2 { 'Rename' }
          form_with model: [@organisation, @project] do |form|
            if @project.errors.any?
              ul do
                @project.errors.full_messages.each { |msg| li { msg } }
              end
            end

            form.label :name
            form.text_field :name, required: true, autofocus: true

            hr

            form.submit 'Rename project'
          end
        end

        section(class: :@danger) do
          h2 { 'Delete' }
          p do
            <<~_
              Deleting this project also unlinks all of its cards. This cannot be
              undone.
            _
          end
          render Components::ConfirmDelete.new([@organisation, @project], label: 'Delete project')
        end
      end
    end
  end
end
