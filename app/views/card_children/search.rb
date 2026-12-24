# frozen_string_literal: true

module Views
  # Adding a card that already exists to a parent. One under another parent says so, and its button
  # moves it.
  class CardChildren::Search < Application
    controller_variable :card, :candidates

    def page_title = I18n.t('cards.child.add_title')

    def view_template
      main(class: :@page) do
        a(href: view_context.card_path(@card), class: :@back) { "← #{@card.title}" }
        h1 { I18n.t('cards.child.add_title') }
        if @card.parent
          p(class: :@notice) { I18n.t('cards.children.is_a_child') }
        else
          render_picker
        end
      end
    end

    private

      def render_picker
        action = view_context.search_card_children_path(@card)
        render Components::Card::Picker.new(candidates: @candidates.children, scope: 'child',
                                            query: @candidates.query, action:) do
          |candidate, attributes|
          form(action: view_context.card_child_path(@card, candidate), method: 'post',
               class: :@command) do
            input(type: 'hidden', name: '_method', value: 'patch')
            input(type: 'hidden', name: 'authenticity_token',
                  value: view_context.form_authenticity_token)
            input(type: 'hidden', name: 'original_parent_id', value: candidate.parent_id.to_s)
            input(type: 'hidden', name: 'q', value: @candidates.query)
            button(**attributes) do
              I18n.t(candidate.parent_id ? 'move_here' : 'choose', scope: 'cards.child')
            end
          end
        end
      end
  end
end
