# frozen_string_literal: true

module Components
  class SiteHeader < Application
    include Phlexible::Rails::ControllerVariables

    controller_variable organisation: { allow_undefined: true },
                        project: { allow_undefined: true }

    def view_template
      header class: :@base do
        div class: :@wordmark do
          a(href: :root) { img(src: '/images/mark.svg', alt: 'Codaset', class: :@mark) }
        end

        if Current.user
          div class: :@selectors do
            render_org_selector

            if @organisation&.persisted?
              div(class: :@slash, aria_hidden: 'true') { '/' }
              render_project_selector
            end
          end

          div class: :@actions do
            a(:button, href: new_card_href, class: :@create_card) do
              span(class: :@create_icon, aria_hidden: 'true') { '+' }
              span(class: :@create_label) { 'Create card' }
            end
            render SiteHeader::UserMenu.new(user: Current.user)
          end
        end
      end
    end

    private

      def new_card_href
        params = {}
        params[:organisation_id] = @organisation.id if @organisation&.persisted?
        params[:project_id]      = @project.id      if @project&.persisted?
        view_context.new_card_path(params)
      end

      def render_org_selector
        organisations = Current.user.organisations.order(:name).to_a
        selected = @organisation if @organisation&.persisted?

        if selected
          div class: :@split do
            a(href: view_context.organisation_path(selected),
              class: :@split_link) { span { selected.name } }
            render SiteHeader::OrgDropdown.new(selected:, organisations:)
          end
        else
          render SiteHeader::OrgDropdown.new(selected: nil, organisations:)
        end
      end

      def render_project_selector
        projects = @organisation.projects.order(:name).to_a
        selected = @project if @project&.persisted?

        if selected
          div class: :@split do
            a(href: view_context.organisation_project_path(@organisation, selected),
              class: :@split_link) { span { selected.name } }
            render SiteHeader::ProjectDropdown.new(
              organisation: @organisation, selected:, projects:
            )
          end
        else
          render SiteHeader::ProjectDropdown.new(
            organisation: @organisation, selected: nil, projects:
          )
        end
      end
  end
end
