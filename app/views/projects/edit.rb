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

        render_workflows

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

    private

      # The workflows the project uses (ADR 0004): one or more, a default among them. Each change is
      # a command (ProjectWorkflowsController). Stopping using one goes through a preview of where
      # its cards land, which is also how a project switches its only workflow for another.
      #
      # Only someone who manages the organisation's workflows may change them, so the list sits in
      # a fieldset disabled for anybody else, as the workflow editor does, with a notice saying
      # why, and offers them none of the controls. The commands refuse them regardless.
      def render_workflows
        manageable = @organisation.manages_workflows?(Current.user)
        used = @project.workflows.active.order(:name).to_a
        others = Workflow.active.where(organisation_id: @project.organisation_id)
                         .where.not(id: used.map(&:id)).order(:name).to_a

        section(class: :@workflows, aria: { labelledby: 'project-workflows' }) do
          h2(id: 'project-workflows') { 'Workflows' }
          p(class: :@hint) do
            'Cards in this project are each on one of these. New cards start on the default.'
          end
          if !manageable
            p(class: :@read_only, data: { read_only: true }) do
              I18n.t('projects.workflows_read_only')
            end
          end
          fieldset(class: :@editable, disabled: !manageable) do
            ul(class: :@workflow_list) do
              used.each { render_used(it, last: used.one?, manageable:) }
            end
            render_add(others) if manageable && others.any?
          end
        end
      end

      def render_used(workflow, last:, manageable:)
        li(class: :@workflow_row) do
          a(href: view_context.cards_path(project_id: @project.id, workflow_id: workflow.id),
            class: :@workflow_name) { workflow.name }
          if workflow.id == @project.default_workflow_id
            span(class: :@default_tag) { 'Default' }
          elsif manageable
            path = view_context.default_organisation_project_workflow_path(@organisation, @project,
                                                                           workflow)
            command_button(path, 'Make default')
          end
          if manageable
            href = view_context.removal_organisation_project_workflow_path(@organisation, @project,
                                                                           workflow)
            a(href:, class: :@remove) { last ? 'Switch to another…' : 'Stop using…' }
          end
        end
      end

      def render_add(others)
        form(action: view_context.organisation_project_workflows_path(@organisation, @project),
             method: 'post', class: :@add) do
          input(type: 'hidden', name: 'authenticity_token',
                value: view_context.form_authenticity_token)
          label(for: 'add-workflow') { 'Also use' }
          select(id: 'add-workflow', name: 'workflow_id') do
            others.each { |workflow| option(value: workflow.id) { workflow.name } }
          end
          button(type: 'submit', data: { variant: 'quiet' }) { 'Add workflow' }
        end
      end

      def command_button(action, label)
        form(action:, method: 'post', class: :@inline_form) do
          input(type: 'hidden', name: '_method', value: 'patch')
          input(type: 'hidden', name: 'authenticity_token',
                value: view_context.form_authenticity_token)
          button(type: 'submit', data: { variant: 'quiet' }) { label }
        end
      end
  end
end
