# frozen_string_literal: true

module Components
  class SiteHeader::OrgDropdown < Proscenium::UI::Dropdown
    prop :selected, _Nilable(::Organisation)
    prop :organisations, _Array(::Organisation)

    def trigger_template
      super do
        if @selected
          # Split mode: the org name is rendered as a sibling link, so the trigger
          # is caret-only and toggles the menu.
          span(data_caret: true, aria_label: 'Switch organisation')
        else
          span { 'Select organisation' }
          span(data_caret: true, aria_hidden: 'true')
        end
      end
    end

    def body_template
      super do
        ul(role: 'none') do
          # No empty state: every user belongs to at least their own personal organisation, which
          # is created with them. See User#create_personal_organisation!.
          @organisations.each { |org| render_option(org) }

          li(role: 'separator', aria_hidden: 'true')

          li(role: 'none') do
            a(href: view_context.new_organisation_path,
              role: 'menuitem') { 'Create organisation...' }
          end
        end
      end
    end

    private

      def render_option(org)
        current = org == @selected
        li(role: 'none', data_row: true) do
          a(href: view_context.organisation_path(org),
            role: 'menuitem',
            aria_current: ('page' if current),
            data_link: true) { org.name }
          # No cog on a personal organisation — it cannot be renamed or deleted, so the only thing
          # behind that link is a page that 404s.
          if !org.personal?
            a(href: view_context.edit_organisation_path(org),
              role: 'menuitem',
              data_edit: true,
              aria_label: "Edit #{org.name}") do
              span(data_cog: true, aria_hidden: 'true')
            end
          end
        end
      end
  end
end
