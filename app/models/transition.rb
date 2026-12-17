# frozen_string_literal: true

class Transition < ApplicationRecord
  belongs_to :stateable, polymorphic: true

  before_create { metadata['client'] = Current.api_client if Current.api_client }

  def client = metadata['client']

  # For a card, `to_state` is the id of the status it moved to. Statuses are archived rather than
  # destroyed, so this always finds one and history can name it. A string column, shared with every
  # other Stateful host, so there is no foreign key — and nothing but a card's rows may be asked.
  belongs_to :status, foreign_key: :to_state, optional: true, inverse_of: false

  # A state change is a write to the *card*, as far as anyone looking at a board is concerned —
  # but `transition_to!` appends a row here without necessarily touching the cards row, so the
  # card's own callbacks may never fire. Signalling from this side is what covers a bare
  # `card.transition_to!(status.id)`. When the change came through the attributes API instead,
  # the card has already buffered an entry and Sync::Buffer merges the two into one broadcast.
  after_create do
    Sync::Buffer.add(stateable, operation: :update) if stateable.is_a?(ModelConcerns::Syncable)
  end

  # Superseded rows are marked `most_recent: NULL`, not `false` — see
  # `Stateful#apply_pending_state_change` — so this matches exactly one row per record. It does NOT
  # match a record that has never transitioned at all: that record has no row here, and its state
  # is `initial_state`. (Every card records a transition when it is created, so for cards that
  # case does not arise.)
  scope :most_recent, -> { where(most_recent: true) }

  scope :for, lambda { |record|
    where stateable_type: record.class.polymorphic_name, stateable_id: record.id
  }
end
