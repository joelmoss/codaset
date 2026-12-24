# frozen_string_literal: true

module Components
  # A search of cards and a button on each result (Card::Candidates). The search is a GET form, so
  # the results are always the server's answer and it works without a script. The block renders
  # each result's form, and is given the button's attributes, which name the card it acts on.
  class Card::Picker < Application
    prop :candidates, _Interface(:limit)
    prop :query, String
    prop :action, String
    # What else the search page needs to stay the same page.
    prop :fields, Hash, default: -> { {} }
    # Under `cards`: the words for having nothing to pick.
    prop :scope, String

    def view_template(&)
      render_search
      return render_empty if cards.empty?

      h2(id: 'picker-results', class: :@section_title) do
        I18n.t(@query.present? ? 'matches' : 'recent', scope: 'cards.picker')
      end
      ul(class: :@results, aria: { labelledby: 'picker-results' }) do
        cards.each { render_card(it, &) }
      end
      p(class: :@more) { I18n.t('cards.picker.more', count: limit) } if more?
    end

    private

      def limit = ::Card::Candidates::LIMIT
      def loaded = @loaded ||= @candidates.limit(limit + 1).to_a
      def cards = loaded.first(limit)
      def more? = loaded.size > limit

      def render_search
        form(action: @action, method: 'get', role: 'search', class: :@search) do
          @fields.each { |name, value| input(type: 'hidden', name: name.to_s, value:) }
          label(for: 'picker-search') { I18n.t('cards.picker.search') }
          div(class: :@search_row) do
            input(type: 'search', id: 'picker-search', name: 'q', value: @query,
                  autocomplete: 'off')
            button(type: 'submit', data: { variant: 'quiet' }) { I18n.t('cards.picker.submit') }
          end
        end
      end

      def render_empty
        key = @query.present? ? 'no_match' : 'no_candidates'
        p(class: :@notice, role: 'status') { I18n.t(key, scope: ['cards', @scope], q: @query) }
      end

      def render_card(card)
        li(class: :@result) do
          div(class: :@result_text) do
            a(href: view_context.card_path(card), id: "candidate-#{card.id}",
              class: :@result_title) { card.title }
            span(id: "candidate-#{card.id}-detail", class: :@result_detail) { detail(card) }
          end
          div(class: :@choose) do
            yield card, { type: 'submit', id: "choose-#{card.id}",
                          aria: { labelledby: "choose-#{card.id} candidate-#{card.id}",
                                  describedby: "candidate-#{card.id}-detail" } }
          end
        end
      end

      # What tells two cards with one title apart, and the parent a card would leave.
      def detail(card)
        [card.number, card.source&.reference,
         card.project&.name || I18n.t('cards.parent.no_project'),
         card.status_label, (I18n.t('cards.children.closed') if card.closed?),
         ("#{I18n.t('cards.parent.child_of')} #{card.parent.title}" if card.parent),
         I18n.t('cards.picker.created', date: card.created_at.to_fs(:long))].compact.join(', ')
      end
  end
end
