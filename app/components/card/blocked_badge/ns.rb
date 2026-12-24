# frozen_string_literal: true

module Components
  # How many open cards a card waits for, beside its status and never in place of it. Renders
  # nothing for one that waits for none, or for a closed one, which has nothing left to start.
  # Lists count them all at once first (Card.count_open_blockers). `href` makes it a link, on the
  # card's own page.
  class Card::BlockedBadge < Application
    prop :card, ::Card, :positional
    prop :href, _Nilable(String), default: nil

    def view_template
      return if @card.closed?

      count = @card.open_blocker_count
      return if count.zero?

      text = I18n.t('cards.dependencies.blocked', count:)
      return a(href: @href, class: :@base) { text } if @href

      span(class: :@base, data: { blocked: count }, title: text) do
        I18n.t('cards.dependencies.blocked_short', count:)
      end
    end
  end
end
