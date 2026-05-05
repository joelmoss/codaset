# frozen_string_literal: true

module Views
  class Cards::Show < Application
    controller_variable resource: :card

    def view_template
      main do
        h1 { @card.title }

        p { @card.description } if @card.description.present?

        a(href: edit_card_path(@card)) { 'Edit' }
      end
    end
  end
end
