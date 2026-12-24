# frozen_string_literal: true

module Components
  # A project's name and code. A new project's code follows its name, as the server would choose it,
  # until the person types their own. Without the script, one left blank is chosen on saving.
  class ProjectForm < Application
    include Phlex::Rails::Helpers::FormWith

    register_element :project_form

    prop :project, ::Project
    prop :submit, String

    def view_template
      project_form(data: { suggest_url: }) do
        form_with model: [@project.organisation, @project] do |form|
          render_errors
          form.label :name
          form.text_field :name, required: true, autofocus: true, placeholder: ('Apollo' if new?),
                                 data: { target: 'name' }, 'on-input': 'suggest'
          form.label :code
          div(class: :@code) do
            form.text_field :code, required: !new?, maxlength: ProjectCode::LONGEST,
                                   autocomplete: 'off', autocapitalize: 'characters',
                                   spellcheck: 'false', aria: { describedby: 'project-code-hint' },
                                   data: { target: 'code' }, 'on-input': 'typed',
                                   'on-change': 'settled'
          end
          p(id: 'project-code-hint', class: :@hint) do
            I18n.t(new? ? 'new' : 'edit', scope: 'projects.code_hint')
          end
          form.submit @submit
        end
      end
    end

    private

      def new? = @project.new_record?

      def suggest_url
        view_context.suggested_code_organisation_projects_path(@project.organisation) if new?
      end

      def render_errors
        return if @project.errors.empty?

        ul(role: 'alert') { @project.errors.full_messages.each { |message| li { message } } }
      end
  end
end
