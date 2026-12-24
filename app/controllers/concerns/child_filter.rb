# frozen_string_literal: true

# "Hide child cards", on every page that offers it: `?children=hidden`, so the choice is in the URL
# with the page's other filters.
module ControllerConcerns::ChildFilter
  private

    # What a link adds to keep the choice, and nothing when children are shown.
    def child_filter = hide_children? ? { children: 'hidden' } : {}
    def hide_children? = params[:children] == 'hidden'
    def without_hidden_children(cards) = hide_children? ? cards.parentless : cards
end
