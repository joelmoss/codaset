# frozen_string_literal: true

# A named set of statuses a card moves through, with the outcomes it can be closed with. Owned by
# one organisation; a personal workflow is simply one owned by a user's personal organisation. See
# ADR 0004 and the Workflows section of CONTEXT.md.
#
# A card's position is one of these statuses, recorded as the status id in `transitions.to_state`
# (see Card). Movement is free for now: every live status reaches every other, itself included.
# Restricted movement and entry rules arrive in later slices and belong here, on the server — see
# ADR 0003.
#
# Statuses, outcomes and workflows are archived, never destroyed, so history can still name them.
class Workflow < ApplicationRecord
  strip_attributes collapse_spaces: true

  belongs_to :organisation

  has_many :stages, -> { order(:position, :id) }, dependent: :destroy, inverse_of: :workflow
  has_many :statuses, dependent: :destroy, inverse_of: :workflow
  has_many :outcomes, dependent: :destroy, inverse_of: :workflow

  scope :active, -> { where(archived_at: nil) }

  validates :name, presence: true

  def to_s = name

  # Where a new card on this workflow starts: the first live status in board order. With a Triage
  # status that is the Triage one, because definitions put it first; without one (Simple to-do,
  # Team kanban) it is the first column.
  def entry_status = statuses.active.in_board_order.first

  # Builds a workflow for the organisation from one of Workflow::Template's definitions.
  def self.create_from_template!(key, organisation:, organisation_default: false)
    Workflow::Template.fetch(key).create_for!(organisation:, organisation_default:)
  end
end
