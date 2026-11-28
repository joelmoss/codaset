# frozen_string_literal: true

module Views
  # The workflows of every organisation you belong to, each linking to its editor, its board across
  # every project using it, and archiving it (which previews where its cards go first).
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
              a(href: cards_path(workflow_id: workflow.id, across: 'organisation'),
                class: :@action) { 'Board' }
              a(href: new_workflow_archive_path(workflow), class: :@action) { 'Archive…' }
            end
          end
        end
      end
    end
  end
end
