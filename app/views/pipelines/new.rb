# frozen_string_literal: true

module Views
  class Pipelines::New < Application
    controller_variable :organisation, :project, :pipeline

    def view_template
      main do
        h1 { "Add a pipeline to #{@project.name}" }
        render Components::Pipeline::Resource::Form.new(@organisation, @project, @pipeline)
      end
    end
  end
end
