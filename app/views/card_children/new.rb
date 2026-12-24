# frozen_string_literal: true

module Views
  # The new-card form, for a child of the card named above it.
  class CardChildren::New < Application
    controller_variable :card, :child

    def page_title = I18n.t('cards.child.new_title')

    def view_template
      main(class: :@page) do
        a(href: view_context.card_path(@card), class: :@back) { "← #{@card.title}" }
        h1 { I18n.t('cards.child.new_title') }
        if @card.parent
          p(class: :@notice) { I18n.t('cards.children.is_a_child') }
        else
          render Components::Card::Resource::Form.new(@child, parent: @card)
        end
      end
    end
  end
end
