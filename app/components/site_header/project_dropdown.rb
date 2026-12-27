# frozen_string_literal: true

module Components
  class SiteHeader::ProjectDropdown < Proscenium::UI::Dropdown
    prop :organisation, ::Organisation
    prop :selected, _Nilable(::Project)
    prop :projects, _Array(::Project)
    # Where choosing a project goes.
    prop :path, Proc

    def trigger_template
      super do
        if @selected
          # Split mode: the project name is rendered as a sibling link, so the
          # trigger is caret-only and toggles the menu.
          span(data_caret: true, aria_label: 'Switch project')
        else
          span { 'Select project' }
          span(data_caret: true, aria_hidden: 'true')
        end
      end
    end

    def body_template
      super do
        ul(role: 'none') do
          if @projects.empty?
            li(role: 'none', data_empty: true) { 'No projects yet' }
          else
            @projects.each { |project| render_option(project) }
          end

          render_create if @organisation.admin?(Current.user)
        end
      end
    end

    private

      def render_create
        li(role: 'separator', aria_hidden: 'true')

        li(role: 'none') do
          a(href: view_context.new_organisation_project_path(@organisation),
            role: 'menuitem') { 'Create project...' }
        end
      end

      # Someone who may not manage the workflows has no project settings to open
      # (ProjectsController#settings_sections).
      def settings?(project)
        @all_settings = @organisation.manages_workflows?(Current.user) if @all_settings.nil?
        return true if @all_settings

        @administered ||= ProjectAdmin.held_by(Current.user).where(project: @projects)
                                      .pluck(:project_id)
        @administered.include?(project.id)
      end

      def render_option(project)
        current = project == @selected
        li(role: 'none', data_row: true) do
          a(href: @path.call(project),
            role: 'menuitem',
            aria_current: ('page' if current),
            data_link: true) { project.name }
          next if !settings?(project)

          a(href: view_context.edit_organisation_project_path(@organisation, project),
            role: 'menuitem',
            data_edit: true,
            aria_label: "Edit #{project.name}") do
            span(data_cog: true, aria_hidden: 'true')
          end
        end
      end
  end
end
