# frozen_string_literal: true

module Sync
  # A single card's detail page.
  #
  # Unlike the board, this one does take an id — but it is the card's id, not a stream name, and
  # it is checked against Card.visible_to before anything is streamed. A client cannot name a
  # stream, only a card it must already be allowed to open.
  class CardChannel < ApplicationCable::Channel
    def subscribed
      card = ::Card.visible_to(current_user).find_by(id: params[:card_id])
      return reject if card.nil?

      # The card, plus the containers whose names the page renders and the occupancy of each
      # status its panel may refuse for being full. Derived from the card rather than taken from
      # the client, so the same "you can only reach what you may already open" property holds for
      # all of them.
      names = Streams.for_card_page(card)
      names.each { |name| stream_from name }
      transmit({ type: 'heads', heads: Stream.head(names) })
    end
  end
end
