# frozen_string_literal: true

module Views
  class Organisations::New < Application
    include Phlex::Rails::Helpers::FormWith

    controller_variable resource: :organisation

    def view_template
      main do
        h1 { 'Create your organisation' }
        p { 'Organisations group your projects and people. Pick a name to get started.' }

        form_with model: @organisation do |form|
          if @organisation.errors.any?
            ul do
              @organisation.errors.full_messages.each { |msg| li { msg } }
            end
          end

          form.label :name
          form.text_field :name, required: true, autofocus: true, placeholder: 'Acme Inc.'

          hr

          form.submit 'Create organisation'
        end
      end
    end
  end
end
