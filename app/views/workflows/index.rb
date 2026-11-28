# frozen_string_literal: true

module Views
  # The workflows of every organisation you belong to, each linking to its editor, its board across
  # every project using it, and archiving it (which previews where its cards go first) for those
  # who manage the organisation's workflows. A linked copy says so, and says when its source has an
  # update waiting; a shared workflow says who it is shared with. The gallery adds another.
  class Workflows::Index < Application
    controller_variable :workflows, :managed

    def page_title = 'Workflows'

    def view_template
      main(class: :@page) do
        header(class: :@header) do
          h1 { 'Workflows' }
          a(href: new_linked_copy_path, class: :@add) { 'Add a workflow' }
        end
        ul(class: :@list) do
          @workflows.each { render_workflow(it) }
        end
      end
    end

    private

      def render_workflow(workflow)
        li do
          a(href: workflow_path(workflow)) { workflow.name }
          span(class: :@owner) do
            plain workflow.organisation.name
            tags(workflow).each { |tag| span(class: :@tag) { tag } }
          end
          if workflow.update_offered?
            a(href: workflow_update_path(workflow), class: :@update) { 'Update available' }
          end
          a(href: cards_path(workflow_id: workflow.id, across: 'organisation'),
            class: :@action) { 'Board' }
          if @managed.include?(workflow.organisation_id)
            a(href: new_workflow_archive_path(workflow), class: :@action) { 'Archive…' }
          end
        end
      end

      def tags(workflow)
        [
          ('Linked copy' if workflow.linked?),
          ('Shared' if workflow.sharing_organisations?),
          ('Public' if workflow.sharing_public?)
        ].compact
      end
  end
end
