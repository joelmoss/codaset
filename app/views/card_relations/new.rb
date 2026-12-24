# frozen_string_literal: true

module Views
  # Finding a card to link for context.
  class CardRelations::New < Application
    controller_variable :card, :candidates

    def page_title = I18n.t('cards.related.pick')

    def view_template
      main(class: :@page) do
        a(href: view_context.card_path(@card), class: :@back) { "← #{@card.title}" }
        h1 { page_title }
        render Components::Card::Picker.new(candidates: @candidates.related, scope: 'related',
                                            query: @candidates.query,
                                            action: view_context.new_card_relation_path(@card)) do
          |candidate, attributes|
          render_choice(candidate, attributes)
        end
      end
    end

    private

      def render_choice(candidate, attributes)
        form(action: view_context.card_relations_path(@card), method: 'post',
             class: :@command) do
          input(type: 'hidden', name: 'authenticity_token',
                value: view_context.form_authenticity_token)
          input(type: 'hidden', name: 'other_id', value: candidate.id)
          input(type: 'hidden', name: 'q', value: @candidates.query)
          button(**attributes) { I18n.t('cards.related.choose') }
        end
      end
  end
end
