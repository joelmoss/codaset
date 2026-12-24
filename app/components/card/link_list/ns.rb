# frozen_string_literal: true

module Components
  # The cards at the other end of some links, each with a button that removes its link. The open
  # ones come before the closed.
  #
  # With no links it renders nothing but still loads its stylesheet, for the first link that a live
  # refresh adds.
  class Card::LinkList < Application
    prop :id, _Nilable(String), default: nil
    # [link, the other card's id] pairs, oldest first.
    prop :links, _Array(_Tuple(ApplicationRecord, String)), default: -> { [] }
    prop :labelledby, _Nilable(String), default: nil
    # What the links say of these cards. A card can be in two lists, so each button names its own.
    prop :kind, _Nilable(_Union('blocked_by', 'blocks', 'related')), default: nil
    # Answers where to remove a link.
    prop :path, _Nilable(Proc), default: nil

    def view_template
      return if @links.empty?

      ul(id: @id, class: :@list, aria: { labelledby: @labelledby }) do
        rows.each { |link, card| render_row(link, card) }
      end
    end

    private

      # A card may be deleted between reading its link and reading the card.
      def rows
        cards = ::Card.where(id: @links.map(&:last)).with_current_status
                      .preload(:project, :current_number, :assignee).index_by(&:id)
        @links.map { |link, id| [link, cards[id]] }.select { |_, card| card }
              .partition { |_, card| !card.closed? }.flatten(1)
      end

      def render_row(link, card)
        li(id: "link-#{link.id}", class: :@item, data: { closed: card.closed? }) do
          render Components::Card::LinkedCard.new(card)
          form(action: @path.call(link), method: 'post', class: :@remove) do
            input(type: 'hidden', name: '_method', value: 'delete')
            input(type: 'hidden', name: 'authenticity_token',
                  value: view_context.form_authenticity_token)
            button(type: 'submit', data: { variant: 'quiet' },
                   aria: { label: I18n.t(@kind, scope: 'cards.links.remove_label',
                                                card: card.title) }) do
              I18n.t('cards.links.remove')
            end
          end
        end
      end
  end
end
