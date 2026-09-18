# frozen_string_literal: true

module Components
  # Type a resource's name to enable its delete button.
  #
  # Organisation, Project and Pipeline each carried a complete copy of this — a module, a custom
  # element, a stylesheet and a test file — differing by one string apiece, for a behaviour that is
  # one line. They had already drifted: Pipeline's stylesheet selected `project-confirm-delete`, so
  # that page rendered unstyled.
  #
  # `models` is the form's target, always an array even for a single record: `form_with` builds the
  # same action and object name either way, and taking one type means the expected name is always
  # `models.last.name` rather than a union to unpack. The button label stays a prop — deriving it
  # from `model_name.human` would be a locale lookup that falls back to the class name silently.
  class ConfirmDelete < Application
    include Phlex::Rails::Helpers::FormWith

    register_element :confirm_delete

    prop :models, Array, :positional
    prop :label, String

    # One per page, so the label's `for` is a fixed id rather than one derived per resource.
    FIELD_ID = 'confirm_delete_name'

    def view_template
      confirm_delete(data: { expected_name: record.name }) do
        form_with model: @models, method: :delete do |form|
          label(for: FIELD_ID) do
            plain 'Type '
            code { record.name }
            plain ' to confirm'
          end
          input(type: 'text', id: FIELD_ID, autocomplete: 'off',
                data: { target: 'input' }, 'on-input': 'toggle')

          form.submit @label, disabled: true, data: { target: 'submit' }
        end
      end
    end

    private

      # The record being deleted is the last of the ancestry chain the form posts to.
      def record = @models.last
  end
end
