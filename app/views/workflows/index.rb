# frozen_string_literal: true

module Views
  # The workflows of every organisation you belong to, each linking to its editor.
  class Workflows::Index < Application
    controller_variable :workflows

    def page_title = 'Workflows'

    def view_template
      main(class: :@page) do
        h1 { 'Workflows' }
        ul(class: :@list) do
          @workflows.each do |workflow|
            li do
              a(href: workflow_path(workflow)) { workflow.name }
              span(class: :@owner) { workflow.organisation.name }
            end
          end
        end
      end
    end
  end
end
