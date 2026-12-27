# frozen_string_literal: true

module Components
  # An organisation's or project's settings: a rail, as the dashboard's, with the way back and a
  # link to each section, beside the sections themselves. The page renders each with `section`.
  class SettingsPage < Application
    prop :title, String
    # What the settings are of, and its page.
    prop :name, String
    prop :path, String
    # Each section's id and heading, in order.
    prop :sections, _Hash(Symbol, String)

    def view_template
      main(class: :@base) do
        div(class: :@rail) do
          a(href: @path) { "← #{@name}" }
          nav(aria: { label: @title }) do
            @sections.each { |id, heading| a(href: "##{id}") { heading } }
          end
        end
        div(class: :@body) do
          h1 { @title }
          yield self
        end
      end
    end

    def section(id, danger: false, &)
      super(id:, class: (:@danger if danger), aria: { labelledby: "#{id}-title" }) do
        h2(id: "#{id}-title") { @sections.fetch(id) }
        yield
      end
    end
  end
end
