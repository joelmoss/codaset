# frozen_string_literal: true

module Components
  class SiteHeader::OrgDropdown < Proscenium::UI::Dropdown
    prop :selected, _Nilable(::Organisation)
    prop :organisations, _Array(::Organisation)

    def trigger_template
      if @selected
        # Split mode: the org name is rendered as a sibling link, so the trigger
        # is caret-only and toggles the menu.
        span(data_caret: true, aria_label: 'Switch organisation')
      else
        span { 'Select organisation' }
        span(data_caret: true, aria_hidden: true)
      end
    end

    def dropdown_template
      ul(role: 'none') do
        if @organisations.empty?
          li(role: 'none', data_empty: true) { 'No organisations yet' }
        else
          @organisations.each { |org| render_option(org) }
        end

        if @selected
          li(role: 'separator', aria_hidden: true)

          li(role: 'none') do
            a(href: view_context.edit_organisation_path(@selected), role: 'menuitem') do
              'Manage organisation…'
            end
          end
        end

        li(role: 'separator', aria_hidden: true)

        li(role: 'none') do
          a(href: view_context.new_organisation_path, role: 'menuitem') { 'Create organisation...' }
        end
      end
    end

    private

      def render_option(org)
        current = org == @selected
        li(role: 'none') do
          a(href: view_context.organisation_path(org),
            role: 'menuitem',
            aria_current: ('page' if current)) { org.name }
        end
      end
  end
end
