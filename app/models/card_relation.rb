# frozen_string_literal: true

# "Related to": two cards linked for context (WORKFLOW.md). It means the same from either end, so it
# is stored once, the lower id first. It has no effect on progress, blocking, closing or what an
# agent picks. Written only by Card::AddRelated, Card::RemoveRelated and Card::Destroy.
class CardRelation < ApplicationRecord
  include ModelConcerns::Syncable

  belongs_to :first, class_name: 'Card', inverse_of: false
  belongs_to :second, class_name: 'Card', inverse_of: false

  scope :of, ->(card_id) { where(first_id: card_id).or(where(second_id: card_id)) }

  # The cards at the other end of a card's links, read in one query.
  def self.cards(card_id)
    links = of(card_id)
    ends = Card.where(id: links.select(:first_id)).or(Card.where(id: links.select(:second_id)))
    ends.where.not(id: card_id)
  end

  def self.between(one, other)
    first, second = [one, other].sort_by(&:id)
    find_by(first:, second:)
  end

  def self.link!(one, other)
    first, second = [one, other].sort_by(&:id)
    create!(first:, second:)
  end

  def other(card) = first_id == card.id ? second : first
  def other_id(card) = first_id == card.id ? second_id : first_id

  # Both cards' pages list it.
  def sync_streams(snapshot)
    [snapshot[:first_id], snapshot[:second_id]].map { Sync::Streams.for_record(it) }
  end
end
