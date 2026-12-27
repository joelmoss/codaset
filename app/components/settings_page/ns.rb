# frozen_string_literal: true

module Components
  # One page of an organisation's or project's settings, beside a rail, as the dashboard's, with the
  # way back and a link to each of the others.
  class SettingsPage < Application
    prop :title, String
    # What the settings are of, and its page.
    prop :name, String
    prop :path, String
    # Each section's heading, by the id it has in its path, and the one on screen.
    prop :sections, _Hash(String, String)
    prop :current, String
    # The path of a section, given its id.
    prop :section_path, Proc
    prop :danger, _Boolean, default: false

    def view_template(&)
      main(class: :@base) do
        div(class: :@rail) do
          a(href: @path) { "← #{@name}" }
          h2 { @title }
          nav(aria: { label: @title }) { @sections.each { |id, heading| render_link(id, heading) } }
        end
        section(id: @current, class: :@body, aria: { labelledby: 'settings-title' }) do
          h1(id: 'settings-title') { @sections.fetch(@current) }
          div(class: (:@danger if @danger), &)
        end
      end
    end

    private

      def render_link(id, heading)
        current = 'page' if id == @current
        a(href: @section_path.call(id), aria: { current: }) { heading }
      end
  end
end
