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

      name = Streams.for_record(card.id)
      stream_from name
      transmit({ type: 'heads', heads: Stream.head([name]) })
    end
  end
end
