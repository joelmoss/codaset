# frozen_string_literal: true

module Components
  # The cards linked to this one for context, which change nothing about it.
  class Card::Related < Application
    prop :card, ::Card

    def view_template
      section(id: 'related', class: :@base, aria: { labelledby: 'related-title' }) do
        h2(id: 'related-title', class: :@title) { I18n.t('cards.related.title') }
        if links.empty?
          p(class: :@empty) { I18n.t('cards.related.empty') }
        else
          render Components::Card::LinkList.new(
            id: 'related-list', labelledby: 'related-title', links:, kind: 'related',
            path: ->(link) { view_context.card_relation_path(@card, link) }
          )
        end
        div(class: :@actions) do
          a(href: view_context.new_card_relation_path(@card),
            data: { variant_button: true, variant: 'quiet' }) { I18n.t('cards.related.add') }
        end
      end
    end

    private

      def links
        @links ||= begin
          relations = CardRelation.of(@card.id).order(:created_at, :id)
          relations.map { [it, it.other_id(@card)] }
        end
      end
  end
end
