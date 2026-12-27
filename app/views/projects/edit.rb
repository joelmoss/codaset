# frozen_string_literal: true

module Views
  class Projects::Edit < Application
    controller_variable :organisation, :project

    SECTIONS = {
      'name' => 'Name and code', 'workflows' => 'Workflows', 'admins' => 'Admins',
      'delete' => 'Delete project'
    }.freeze

    def view_template
      render Components::SettingsPage.new(
        title: 'Project settings', name:, current: section_id,
        sections: SECTIONS.slice(*view_context.settings_sections),
        path: view_context.organisation_project_path(@organisation, @project),
        danger: section_id == 'delete',
        section_path: ->(id) { section_path(id) }
      ) do
        case section_id
        when 'workflows' then render_workflows
        when 'admins' then render_admins
        when 'delete' then render_delete
        else render Components::ProjectForm.new(project: @project, submit: 'Save changes')
        end
      end
    end

    def page_title = "#{SECTIONS.fetch(section_id)} · #{name} settings"

    private

      # From the path alone: a rename that is refused renders this page from its own path, where
      # the name is what needs correcting.
      def section_id = request.path_parameters.fetch(:section, 'name')

      def section_path(id)
        return view_context.edit_organisation_project_path(@organisation, @project) if id == 'name'

        view_context.settings_organisation_project_path(@organisation, @project, id)
      end

      # A rename that failed leaves the refused name on the record.
      def name = @project.name_in_database

      def render_delete
        p { 'Deleting this project also unlinks all of its cards. This cannot be undone.' }
        render Components::ConfirmDelete.new([@organisation, @project], label: 'Delete project')
      end

      # Everyone in the organisation. Its admins are this project's too, by being that, so there is
      # nothing to make them; one who was also made an admin of the project can be unmade.
      def render_admins
        memberships = @organisation.organisation_memberships.includes(:user)
                                   .order('users.email_address').references(:users)
        named = @project.project_admins.pluck(:organisation_membership_id)

        p do
          <<~_.squish
            Admins change this project's settings, choose its other admins, and can delete it. The
            organisation's admins are always admins here.
          _
        end
        ul(role: 'list') { memberships.each { render_member(it, named: named.include?(it.id)) } }
      end

      def render_member(membership, named:)
        if named || !membership.admin?
          path = view_context.organisation_project_admin_path(@organisation, @project,
                                                              membership.user_id)
        end
        tags = [('Organisation admin' if membership.admin?), ('Admin' if named)].compact
        render Components::MemberRow.new(user: membership.user, tags:, path:, admin: named)
      end

      # The workflows the project uses (ADR 0004): one or more, a default among them. Each change is
      # a command (ProjectWorkflowsController). Stopping using one goes through a preview of where
      # its cards land, which is also how a project switches its only workflow for another.
      #
      # Only someone who manages them (Project#manages_workflows?) may change them, so nobody else
      # has this section (ProjectsController#settings_sections). The commands refuse them anyway.
      def render_workflows
        used = @project.workflows.active.order(:name).to_a
        others = Workflow.active.where(organisation_id: @project.organisation_id)
                         .where.not(id: used.map(&:id)).order(:name).to_a

        p { 'Cards in this project are each on one of these. New cards start on the default.' }
        ul(role: 'list') { used.each { render_used(it, last: used.one?) } }
        render_add(others) if others.any?
      end

      def render_used(workflow, last:)
        li do
          a(href: view_context.cards_path(project_id: @project.id, workflow_id: workflow.id),
            class: :@workflow_name) { workflow.name }
          if workflow.id == @project.default_workflow_id
            span(data: { tag: true }) { 'Default' }
          else
            path = view_context.default_organisation_project_workflow_path(@organisation, @project,
                                                                           workflow)
            command_button(path, 'Make default')
          end
          href = view_context.removal_organisation_project_workflow_path(@organisation, @project,
                                                                         workflow)
          a(href:, class: :@remove) { last ? 'Switch to another…' : 'Stop using…' }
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
