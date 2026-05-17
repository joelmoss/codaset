# frozen_string_literal: true

module Components
  class Project::ConfirmDelete::Component < Application
    include Phlex::Rails::Helpers::FormWith

    register_element :project_confirm_delete

    prop :organisation, ::Organisation, :positional
    prop :project, ::Project, :positional

    def view_template
      project_confirm_delete(data: { expected_name: @project.name }) do
        form_with model: [@organisation, @project], method: :delete do |form|
          label(for: 'project_confirm_name') do
            plain 'Type '
            code { @project.name }
            plain ' to confirm'
          end
          input(type: 'text',
                id: 'project_confirm_name',
                autocomplete: 'off',
                data: { target: 'input' },
                'on-input': 'toggle')

          form.submit 'Delete project',
                      disabled: true,
                      data: { target: 'submit' }
        end
      end
    end
  end
end
