# frozen_string_literal: true

module Components
  # Opens the board on screen again with its child cards hidden, or shown. A link, so the choice
  # stays in the URL. `path` answers the board's path with the filter it is given.
  class Card::ChildFilter < Application
    prop :filter, Hash, :positional
    prop :path, Proc

    def view_template
      hidden = @filter.present?
      a(href: @path.call(hidden ? {} : { children: 'hidden' }), class: :@base) do
        I18n.t(hidden ? 'show' : 'hide', scope: 'cards.child_filter')
      end
    end
  end
end
