# frozen_string_literal: true

module Components
  class Pipeline::ConfirmDelete < Application
    include Phlex::Rails::Helpers::FormWith

    register_element :pipeline_confirm_delete

    prop :organisation, ::Organisation, :positional
    prop :project, ::Project, :positional
    prop :pipeline, ::Pipeline, :positional

    def view_template
      pipeline_confirm_delete(data: { expected_name: @pipeline.name }) do
        form_with model: [@organisation, @project, @pipeline], method: :delete do |form|
          label(for: 'pipeline_confirm_name') do
            plain 'Type '
            code { @pipeline.name }
            plain ' to confirm'
          end
          input(type: 'text',
                id: 'pipeline_confirm_name',
                autocomplete: 'off',
                data: { target: 'input' },
                'on-input': 'toggle')

          form.submit 'Delete pipeline', disabled: true, data: { target: 'submit' }
        end
      end
    end
  end
end
