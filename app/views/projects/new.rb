# frozen_string_literal: true

module Views
  class Projects::New < Application
    controller_variable :organisation, :project

    def view_template
      main do
        h1 { "Create your first project in #{@organisation.name}" }
        render Components::ProjectForm.new(project: @project, submit: 'Create project')
      end
    end
  end
end
