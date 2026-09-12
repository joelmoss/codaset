# frozen_string_literal: true

class Transition < ApplicationRecord
  belongs_to :stateable, polymorphic: true

  # A state change is a write to the *card*, as far as anyone looking at a board is concerned —
  # but `transition_to!` appends a row here without necessarily touching the cards row, so the
  # card's own callbacks may never fire. Signalling from this side is what covers a bare
  # `card.transition_to!('dev:done')`. When the change came through the attributes API instead,
  # the card has already buffered an entry and Sync::Buffer merges the two into one broadcast.
  after_create do
    Sync::Buffer.add(stateable, operation: :update) if stateable.is_a?(ModelConcerns::Syncable)
  end

  scope :most_recent, -> { where(most_recent: true) }
  scope :for, lambda { |record|
    where stateable_type: record.class.polymorphic_name, stateable_id: record.id
  }
end
