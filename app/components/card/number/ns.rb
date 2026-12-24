# frozen_string_literal: true

module Components
  # A card's number, such as CODA-12. Renders nothing for a card in no project. Lists preload
  # `project` and `current_number`.
  class Card::Number < Application
    prop :card, ::Card, :positional

    def view_template
      number = @card.number
      span(class: :@base, data: { card_number: true }) { number } if number
    end
  end
end
