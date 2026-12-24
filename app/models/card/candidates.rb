# frozen_string_literal: true

# The cards one card could be linked to, newest activity first, for the pages that search for a
# parent or a child. Only cards the viewer can see, in the card's organisation, that
# Card::SetParent would accept.
class Card::Candidates
  LIMIT = 20
  CARD_ID = /\h{8}-\h{4}-\h{4}-\h{4}-\h{12}/

  attr_reader :query

  # `query` is what the person typed: words, a reference, or a card's link or id, which finds that
  # card alone however many share its title.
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

  private

    def matching
      visible = Card::DashboardQuery.new(user: @viewer, organisation_id: @card.organisation_id)
      id = @query[CARD_ID]
      cards = visible.cards(view: 'recent', search: (@query if !id))
      cards = cards.where(id:) if id
      cards.where.not(id: @card.id).with_current_status.preload(:project, :source, :parent)
    end
end
