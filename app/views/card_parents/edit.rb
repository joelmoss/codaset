# frozen_string_literal: true

module Views
  # Choosing a card's parent: the one it has now, and a search of the cards it could go under.
  class CardParents::Edit < Application
    controller_variable :card, :candidates

    def page_title = I18n.t('cards.parent.title')

    def view_template
      main(class: :@page) do
        a(href: view_context.card_path(@card), class: :@back) { "← #{@card.title}" }
        h1 { I18n.t('cards.parent.title') }
        render_current
        if @card.children.exists?
          p(class: :@notice) { I18n.t('cards.parent.has_children') }
        else
          render_picker
        end
      end
    end

    private

      def render_current
        return p(class: :@lede) { I18n.t('cards.parent.none') } if @card.parent.nil?

        div(class: :@current) do
          p(class: :@lede) do
            plain "#{I18n.t('cards.parent.current')} "
            a(href: view_context.card_path(@card.parent)) { @card.parent.title }
            plain ". #{I18n.t('cards.parent.replaces')}"
          end
          command_form('delete') do
            button(type: 'submit', data: { variant: 'quiet' }) { I18n.t('cards.parent.remove') }
          end
        end
      end

      def render_picker
        render Components::Card::Picker.new(candidates: @candidates.parents, scope: 'parent',
                                            query: @candidates.query,
                                            action: view_context.edit_card_parent_path(@card)) do
          |candidate, attributes|
          command_form('patch') do
            input(type: 'hidden', name: 'parent_id', value: candidate.id)
            button(**attributes) { I18n.t('cards.parent.choose') }
          end
        end
      end

      def command_form(method)
        form(action: view_context.card_parent_path(@card), method: 'post', class: :@command) do
          input(type: 'hidden', name: '_method', value: method)
          input(type: 'hidden', name: 'authenticity_token',
                value: view_context.form_authenticity_token)
          input(type: 'hidden', name: 'original_parent_id', value: @card.parent_id.to_s)
          input(type: 'hidden', name: 'q', value: @candidates.query)
          yield
        end
      end
  end
end
