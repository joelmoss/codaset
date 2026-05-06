# frozen_string_literal: true

module Components
  class SiteHeader::Component < Application
    include Phlexible::Rails::ControllerVariables

    controller_variable organisation: { allow_undefined: true },
                        project: { allow_undefined: true }

    def view_template
      header class: :@base do
        div class: :@wordmark do
          a(href: :root) { 'Codaset' }
        end

        div class: :@breadcrumbs do
          if @organisation
            div class: :@organisation do
              a(href: @organisation) { @organisation.name }
            end
          end

          div(class: :@slash) { '/' }

          if @project
            div class: :@project do
              a(href: [@organisation, @project]) { @project.name }
            end
          end
        end

        div class: :@actions do
          a(href: :new_card, class: :@create_card) { 'Create card' }
        end
      end
    end
  end
end
