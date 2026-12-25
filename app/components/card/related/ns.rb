# frozen_string_literal: true

module Components
  # The cards linked to this one for context, which change nothing about it.
  #
  # With no links it renders nothing but still loads its stylesheet, for the first link that a live
  # refresh adds.
  class Card::Related < Application
    prop :card, ::Card
    # [link, the other card's id] pairs, oldest first.
    prop :links, _Array(_Tuple(ApplicationRecord, String))

    def view_template
      return if @links.empty?

      section(id: 'related', tabindex: -1, data: { card_section: true },
              aria: { labelledby: 'related-title' }) do
        h2(id: 'related-title', data: { section_heading: true }) { I18n.t('cards.related.title') }
        render Components::Card::LinkList.new(
          id: 'related-list', labelledby: 'related-title', links: @links, kind: 'related',
          path: ->(link) { view_context.card_relation_path(@card, link) }
        )
        div(class: :@actions) do
          a(href: view_context.new_card_relation_path(@card),
            data: { variant_button: true, variant: 'quiet' }) { I18n.t('cards.related.add') }
        end
      end
    end
  end
end
