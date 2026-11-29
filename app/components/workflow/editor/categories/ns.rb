# frozen_string_literal: true

module Components
  # What the five fixed categories do: a legend, not an editor.
  class Workflow::Editor::Categories < Workflow::Editor::Part
    def view_template
      section(class: :@panel, aria: { labelledby: 'categories-title' }) do
        panel_head('categories-title', 'What the categories do', <<~_.squish)
          The five categories are fixed. They are how Codaset understands any workflow, whatever
          its statuses are called.
        _
        dl(class: :@legend) do
          ::Status.categories.each_key do |category|
            div do
              dt do
                span(class: :@legend_dot,
                     data: { colour: ::Status::DEFAULT_COLOURS.fetch(category.to_sym) })
                plain ::Status.human_category(category)
              end
              dd { t("statuses.category_hints.#{category}") }
            end
          end
        end
      end
    end
  end
end
