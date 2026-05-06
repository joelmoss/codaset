# frozen_string_literal: true

module Views
  class Cards::Index < Application
    controller_variable resource: :cards

    def view_template
      main do
        @cards.each do |card|
          h1 { card.title }

          p { card.description } if card.description.present?

          a(href: edit_card_path(card)) { 'Edit' }
        end
      end
    end
  end
end
