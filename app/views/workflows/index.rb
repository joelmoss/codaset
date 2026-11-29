# frozen_string_literal: true

module Views
  # The workflows of every organisation you belong to, each linking to its editor, its board across
  # every project using it, and archiving it (which previews where its cards go first) for those
  # who manage the organisation's workflows. A linked copy says so, and says when its source has an
  # update waiting; a shared workflow says who it is shared with. New workflow makes a blank one in
  # an organisation whose workflows you manage, Duplicate an independent copy of one, and the
  # gallery links one in.
  class Workflows::Index < Application
    controller_variable :workflows, :managed, :creatable

    def page_title = 'Workflows'

    def view_template
      main(class: :@page) do
        header(class: :@header) do
          h1 { 'Workflows' }
          div(class: :@actions) do
            a(href: view_context.new_linked_copy_path,
              data: { variant_button: true, variant: 'quiet' }) do
              'Browse the gallery'
            end
            render_new_workflow
          end
        end
        ul(class: :@list) do
          @workflows.each { render_workflow(it) }
        end
      end
    end

    private

      # A blank workflow, in whichever organisation you pick when you manage more than one.
      def render_new_workflow
        return if @creatable.empty?

        form(action: view_context.workflows_path, method: 'post', class: :@new) do
          authenticity_token
          if @creatable.one?
            input(type: 'hidden', name: 'organisation_id', value: @creatable.first.id)
          else
            label(for: 'new-workflow-organisation', class: :@visually_hidden) do
              'Organisation for the new workflow'
            end
            select(id: 'new-workflow-organisation', name: 'organisation_id',
                   class: :@organisation) do
              @creatable.each do |organisation|
                option(value: organisation.id) { organisation.name }
              end
            end
          end
          button(type: 'submit') { 'New workflow' }
        end
      end

      def authenticity_token
        input(type: 'hidden', name: 'authenticity_token',
              value: view_context.form_authenticity_token)
      end

      def render_workflow(workflow)
        li do
          a(href: view_context.workflow_path(workflow)) { workflow.name }
          span(class: :@owner) do
            plain workflow.organisation.name
            tags(workflow).each { |tag| span(class: :@tag) { tag } }
          end
          if workflow.update_offered?
            a(href: view_context.workflow_update_path(workflow), class: :@update) do
              'Update available'
            end
          end
          a(href: view_context.cards_path(workflow_id: workflow.id, across: 'organisation'),
            class: :@action) { 'Board' }
          if @managed.include?(workflow.organisation_id)
            form(action: view_context.workflow_duplicate_path(workflow), method: 'post',
                 class: :@action, data: { as: 'link' }) do
              authenticity_token
              button(type: 'submit') { 'Duplicate' }
            end
            a(href: view_context.new_workflow_archive_path(workflow), class: :@action) do
              'Archive…'
            end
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
