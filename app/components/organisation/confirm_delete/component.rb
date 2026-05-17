# frozen_string_literal: true

module Components
  class Organisation::ConfirmDelete::Component < Application
    include Phlex::Rails::Helpers::FormWith

    register_element :organisation_confirm_delete

    prop :organisation, ::Organisation, :positional

    def view_template
      organisation_confirm_delete(data: { expected_name: @organisation.name }) do
        form_with model: @organisation, method: :delete do |form|
          label(for: 'organisation_confirm_name') do
            plain 'Type '
            strong { @organisation.name }
            plain ' to confirm'
          end
          input(type: 'text',
                id: 'organisation_confirm_name',
                autocomplete: 'off',
                data: { target: 'input' },
                'on-input': 'toggle')

          form.submit 'Delete organisation',
                      disabled: true,
                      data: { target: 'submit' }
        end
      end
    end
  end
end
