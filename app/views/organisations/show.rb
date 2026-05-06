# frozen_string_literal: true

module Views
  class Organisations::Show < Application
    controller_variable resource: :organisation

    def view_template
      main do
        section do
          ul do
            @organisation.projects.order(:created_at).each do |project|
              li do
                a(href: organisation_project_path(@organisation, project)) { project.name }
              end
            end
          end
        end
      end
    end
  end
end
