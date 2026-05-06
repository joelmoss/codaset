# frozen_string_literal: true

module Views
  class Home::Show < Application
    controller_variable :cards

    def view_template
      main do
        section do
          ul do
            @cards.each do |card|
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
