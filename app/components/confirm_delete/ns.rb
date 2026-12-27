# frozen_string_literal: true

module Components
  # Type a resource's name to enable its delete button.
  #
  # Every resource with a delete page carried a complete copy of this — a module, a custom
  # element, a stylesheet and a test file — differing by one string apiece, for a behaviour that is
  # one line. They had already drifted: one stylesheet selected another resource's
  # `project-confirm-delete`, so that page rendered unstyled.
  #
  # `models` is the form's target, always an array even for a single record: `form_with` builds the
  # same action and object name either way, and taking one type means the expected name is always
  # `models.last.name` rather than a union to unpack. The button label stays a prop — deriving it
  # from `model_name.human` would be a locale lookup that falls back to the class name silently.
  class ConfirmDelete < Application
    include Phlex::Rails::Helpers::FormWith

    register_element :confirm_delete

    # Typed per element, not just as an Array. The three components this replaced each declared
    # `prop :organisation, ::Organisation` and so on, and a bare `Array` gave that up: a chain in
    # the wrong order built cleanly and then rendered both the wrong route and the wrong expected
    # name, which is the one value the confirmation gate compares against.
    prop :models, _Array(::ApplicationRecord), :positional
    prop :label, String

    # One per page, so the label's `for` is a fixed id rather than one derived per resource.
    FIELD_ID = 'confirm_delete_name'

    def view_template
      # The saved name. A rename that was refused leaves the refused one, even a blank, on the
      # record, and the page is rendered again with it.
      name = record.name_in_database
      confirm_delete(data: { expected_name: name }) do
        form_with model: @models, method: :delete do |form|
          label(for: FIELD_ID) do
            plain 'Type '
            code { name }
            plain ' to confirm'
          end
          input(type: 'text', id: FIELD_ID, autocomplete: 'off',
                data: { target: 'input' }, 'on-input': 'toggle')

          form.submit @label, disabled: true, data: { target: 'submit' }
        end
      end
    end

    private

      # The record being deleted is the last of the ancestry chain the form posts to. An empty
      # chain would render a form posting to nowhere with nothing to type, so it says so here
      # rather than failing on `nil.name` three lines further in.
      def record
        @models.last || raise(ArgumentError, 'ConfirmDelete needs at least one model')
      end
  end
end
