# frozen_string_literal: true

module Components
  # Opens the board on screen again with another choice of cards: children hidden or shown, and all
  # cards, only the blocked ones or only the others. Links, so the choice stays in the URL. `path`
  # answers the board's path with the filters it is given.
  class Card::Filters < Application
    # Each choice of the blocked filter and its words, under `cards.blocked_filter`.
    BLOCKED = { nil => 'all', 'yes' => 'only_yes', 'no' => 'only_no' }.freeze

    prop :filters, Hash, :positional
    prop :path, Proc

    def view_template
      hidden = @filters[:children]
      link(hidden ? 'show' : 'hide', 'cards.child_filter', children: hidden ? nil : 'hidden')
      nav(class: :@group, aria: { label: I18n.t('cards.blocked_filter.label') }) do
        BLOCKED.each do |blocked, key|
          link(key, 'cards.blocked_filter', current: blocked == @filters[:blocked], blocked:)
        end
      end
    end

    private

      def link(key, scope, current: false, **change)
        a(href: @path.call(@filters.merge(change).compact), class: :@link,
          aria: { current: ('true' if current) }) { I18n.t(key, scope:) }
      end
  end
end
