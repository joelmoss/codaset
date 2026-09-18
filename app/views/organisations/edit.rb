# frozen_string_literal: true

module Views
  class Organisations::Edit < Application
    include Phlex::Rails::Helpers::FormWith

    controller_variable resource: :organisation

    def view_template
      main do
        h1 { 'Manage organisation' }

        section do
          h2 { 'Rename' }
          form_with model: @organisation do |form|
            if @organisation.errors.any?
              ul do
                @organisation.errors.full_messages.each { |msg| li { msg } }
              end
            end

            form.label :name
            form.text_field :name, required: true, autofocus: true

            hr

            form.submit 'Rename organisation'
          end
        end

        section(class: :@danger) do
          h2 { 'Delete' }
          p do
            <<~_
              Deleting this organisation also deletes all of its projects and cards.
              This cannot be undone.
            _
          end
          render Components::ConfirmDelete.new([@organisation], label: 'Delete organisation')
        end
      end
    end
  end
end
