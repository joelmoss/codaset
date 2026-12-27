# frozen_string_literal: true

module Views
  class Projects::Edit < Application
    controller_variable :organisation, :project

    SECTIONS = {
      name: 'Name and code', workflows: 'Workflows', delete: 'Delete project'
    }.freeze

    def view_template
      # A rename that failed leaves the refused name on the record.
      name = @project.name_in_database
      path = view_context.organisation_project_path(@organisation, @project)
      render Components::SettingsPage.new(title: 'Project settings', name:, path:,
                                          sections: SECTIONS) do |page|
        page.section(:name) do
          render Components::ProjectForm.new(project: @project, submit: 'Save changes')
        end
        page.section(:workflows) { render_workflows }
        page.section(:delete, danger: true) do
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

        p { 'Cards in this project are each on one of these. New cards start on the default.' }
        if !manageable
          p(class: :@read_only, data: { read_only: true }) do
            I18n.t('projects.workflows_read_only')
          end
        end
        fieldset(class: :@editable, disabled: !manageable) do
          ul(role: 'list') { used.each { render_used(it, last: used.one?, manageable:) } }
          render_add(others) if manageable && others.any?
        end
      end

      def render_used(workflow, last:, manageable:)
        li do
          a(href: view_context.cards_path(project_id: @project.id, workflow_id: workflow.id),
            class: :@workflow_name) { workflow.name }
          if workflow.id == @project.default_workflow_id
            span(data: { tag: true }) { 'Default' }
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
        form(action:, method: 'post') do
          input(type: 'hidden', name: '_method', value: 'patch')
          input(type: 'hidden', name: 'authenticity_token',
                value: view_context.form_authenticity_token)
          button(type: 'submit', data: { variant: 'quiet' }) { label }
        end
      end
  end
end
