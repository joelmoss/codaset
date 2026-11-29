# frozen_string_literal: true

module Views
  class Organisations::Index < Application
    controller_variable resource: :organisations

    def view_template
      main do
        h1 { 'Your organisations' }

        section do
          ul do
            @organisations.each do |organisation|
              li do
                a(href: view_context.organisation_path(organisation)) { organisation.name }
              end
            end
          end
        end

        a(href: view_context.new_organisation_path) { 'Create organisation' }
      end
    end
  end
end
