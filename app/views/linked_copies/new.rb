# frozen_string_literal: true

module Views
  # The gallery (ADR 0004): pick a template, or a workflow shared with you, and it is linked into
  # the organisation chosen at the top as a linked copy, which is offered the source's later
  # changes as updates.
  class LinkedCopies::New < Application
    controller_variable :organisation, :organisations, :templates, :shared

    def page_title = 'Add a workflow'

    def view_template
      main(class: :@page) do
        a(href: view_context.workflows_path, class: :@back) { '← Workflows' }
        h1 { 'Add a workflow' }
        p(class: :@lede) do
          <<~_.squish
            Start from a template, or from a workflow shared with you. It is linked to where it
            came from, so its improvements are offered to you as updates, and you can detach it
            whenever you want to make it your own.
          _
        end
        render_organisation_picker if @organisations.size > 1

        form(action: view_context.linked_copies_path, method: 'post', class: :@form) do
          input(type: 'hidden', name: 'authenticity_token',
                value: view_context.form_authenticity_token)
          input(type: 'hidden', name: 'organisation_id', value: @organisation.id)
          section(aria: { labelledby: 'templates-title' }) do
            h2(id: 'templates-title', class: :@section_title) { 'Templates' }
            render Components::Workflow::Gallery.new(name: 'workflow_id', label: 'Templates',
                                                     options: template_options)
          end
          render_shared
          div(class: :@actions) do
            button(type: 'submit') { "Add to #{@organisation.name}" }
          end
        end
      end
    end

    private

      def template_options
        @templates.map { |template, workflow| [workflow.id, workflow, template.blurb] }
      end

      def render_organisation_picker
        form(action: view_context.new_linked_copy_path, method: 'get', class: :@picker,
             data: { autosubmit_choice: true }) do
          label(for: 'organisation') { 'Add it to' }
          select(id: 'organisation', name: 'organisation_id') do
            @organisations.each do |organisation|
              option(value: organisation.id, selected: organisation == @organisation) do
                organisation.name
              end
            end
          end
          button(type: 'submit', data: { variant: 'quiet' }) { 'Choose' }
        end
      end

      def render_shared
        section(aria: { labelledby: 'shared-title' }) do
          h2(id: 'shared-title', class: :@section_title) { 'Shared with you' }
          if @shared.empty?
            p(class: :@empty) do
              <<~_.squish
                Nothing yet. A workflow appears here when one of your other organisations shares
                it with its members' organisations, or anyone makes one public.
              _
            end
          else
            render Components::Workflow::Gallery.new(
              name: 'workflow_id', label: 'Shared with you',
              options: @shared.map { [it.id, it, sharing_note(it)] }
            )
          end
        end
      end

      def sharing_note(workflow)
        workflow.sharing_public? ? 'Public.' : 'Shared with its members’ organisations.'
      end
  end
end
