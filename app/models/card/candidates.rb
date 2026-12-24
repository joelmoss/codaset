# frozen_string_literal: true

# The cards one card could be linked to, newest activity first, for the pages that search for a
# parent, a child, a blocker, a card to block or a related card. Only cards the viewer can see, in
# the card's organisation, that aren't linked that way already.
class Card::Candidates
  LIMIT = 20
  CARD_ID = /\h{8}-\h{4}-\h{4}-\h{4}-\h{12}/

  attr_reader :query

  # `query` is what the person typed: words, a reference, or a card's number, link or id, which
  # finds that card alone however many share its title or mention it.
  def initialize(card, viewer:, query: nil)
    @card = card
    @viewer = viewer
    @query = query.to_s.strip
  end

  def parents
    matching.where(parent_id: nil).where.not(id: @card.parent_id)
  end

  # A card already under another parent is one of these; the page says which.
  def children
    matching.where('cards.parent_id IS DISTINCT FROM ?', @card.id)
            .where.not(id: Card.where.not(parent_id: nil).select(:parent_id))
  end

  def blockers = matching.where.not(id: @card.blocker_links.select(:blocker_id))
  def related = matching.where.not(id: CardRelation.cards(@card.id).select(:id))
  def blocked = matching.where.not(id: @card.blocked_links.select(:blocked_id))

  private

    def matching
      visible = Card::DashboardQuery.new(user: @viewer, organisation_id: @card.organisation_id)
      cards = named(visible.cards(view: 'recent')) || visible.cards(view: 'recent', search: @query)
      cards.where.not(id: @card.id).with_current_status.with_number.preload(:source, :parent)
    end

    # The one card that an id or a number names, if it does. Other cards may mention the number.
    def named(cards)
      return cards.where(id: @query[CARD_ID]) if @query.match?(CARD_ID)

      numbered = cards.where(id: CardNumber.matching(@query).select(:card_id))
      numbered if numbered.exists?
    end
end
