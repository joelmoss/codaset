# frozen_string_literal: true

module Components
  # Opens the board on screen again with its child cards hidden, or shown. A link, so the choice
  # stays in the URL with everything else the board was opened with.
  class Card::ChildFilter < Application
    prop :hidden, _Boolean

    def view_template
      # A refetched fragment is asked for with a parameter of its own, which no link should keep.
      query = view_context.request.query_parameters.except('children', 'sync_fragment')
      query = query.merge('children' => 'hidden') if !@hidden
      a(href: view_context.url_for(params: query, only_path: true), class: :@base) do
        I18n.t(@hidden ? 'show' : 'hide', scope: 'cards.child_filter')
      end
    end
  end
end
