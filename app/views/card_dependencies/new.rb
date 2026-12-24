# frozen_string_literal: true

module Views
  # Finding the card at the other end of a dependency. One that would make cards wait for each other
  # is offered too, and refused with the way round it would make.
  class CardDependencies::New < Application
    controller_variable :card, :candidates, :as

    def page_title = I18n.t(@as, scope: 'cards.dependencies.pick')

    def view_template
      main(class: :@page) do
        a(href: view_context.card_path(@card), class: :@back) { "← #{@card.title}" }
        h1 { page_title }
        cards = @as == 'blocks' ? @candidates.blocked : @candidates.blockers
        render Components::Card::Picker.new(candidates: cards, scope: 'dependencies',
                                            query: @candidates.query, fields: { as: @as },
                                            action: view_context.new_card_dependency_path(@card)) do
          |candidate, attributes|
          render_choice(candidate, attributes)
        end
      end
    end

    private

      def render_choice(candidate, attributes)
        form(action: view_context.card_dependencies_path(@card), method: 'post',
             class: :@command) do
          input(type: 'hidden', name: 'authenticity_token',
                value: view_context.form_authenticity_token)
          { other_id: candidate.id, as: @as, q: @candidates.query }.each do |name, value|
            input(type: 'hidden', name: name.to_s, value:)
          end
          button(**attributes) { I18n.t('cards.dependencies.choose') }
        end
      end
  end
end
