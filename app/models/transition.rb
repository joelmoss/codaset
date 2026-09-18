# frozen_string_literal: true

class Transition < ApplicationRecord
  belongs_to :stateable, polymorphic: true

  # The pipeline half of a card's position. NULL means triage, which is the only lane with no
  # pipeline. Optional because of that, and because history rows outlive a deleted pipeline: the
  # FK nullifies rather than cascading, so an old row can name a pipeline that no longer exists.
  belongs_to :pipeline, optional: true

  # A state change is a write to the *card*, as far as anyone looking at a board is concerned —
  # but `transition_to!` appends a row here without necessarily touching the cards row, so the
  # card's own callbacks may never fire. Signalling from this side is what covers a bare
  # `card.transition_to!('dev:done')`. When the change came through the attributes API instead,
  # the card has already buffered an entry and Sync::Buffer merges the two into one broadcast.
  after_create do
    Sync::Buffer.add(stateable, operation: :update) if stateable.is_a?(ModelConcerns::Syncable)
  end

  # Superseded rows are marked `most_recent: NULL`, not `false` — see
  # `Stateful#apply_pending_state_change` — so this matches exactly one row per record. It does NOT
  # match a record that has never transitioned at all: that record has no row here, and its state
  # is `initial_state`. Joining through this scope therefore means "records that have moved", which
  # is right for asking where a card is and wrong for asking about every card. The scope that keeps
  # the never-moved ones is `Stateful.with_current_state`, and it LEFT JOINs for exactly that
  # reason.
  scope :most_recent, -> { where(most_recent: true) }

  scope :for, lambda { |record|
    where stateable_type: record.class.polymorphic_name, stateable_id: record.id
  }

  # One card's current position, as transition columns. `pipeline_id: nil` is triage — but only for
  # a card that has a row at all, so `Card.at` handles the never-moved case separately rather than
  # asking here. See CONTEXT.md.
  scope :at_position, lambda { |pipeline_id, lane|
    most_recent.where(stateable_type: 'Card', pipeline_id:, to_state: lane)
  }

  # Every card currently in these pipelines, whatever lane. The pipeline half of a position on its
  # own — see docs/adr/0001-position-is-always-whole.md for why this is a separate question rather
  # than a Position with no lane.
  scope :in_pipelines, lambda { |pipeline_ids|
    most_recent.where(stateable_type: 'Card', pipeline_id: pipeline_ids)
  }

  # The ids of cards that have moved out of triage and stayed out. `Card.at` anti-joins against
  # this rather than selecting triage directly, because the other shape of triage — a card that has
  # never transitioned — has no row here to select.
  scope :left_triage, lambda {
    most_recent.where(stateable_type: 'Card').where.not(to_state: Card::Position::TRIAGE)
               .select(:stateable_id)
  }
end
