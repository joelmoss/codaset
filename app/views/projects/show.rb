# frozen_string_literal: true

module Views
  class Projects::Show < Application
    controller_variable :organisation, :project

    def view_template
      main do
        h1 { @project.name }

        section do
          ul do
            @project.cards.order(:created_at).each do |card|
              li do
                a(href: card_path(card)) { card.title }
                p { card.description } if card.description.present?
              end
            end
          end
        end
      end
    end
  end
end
