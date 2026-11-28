# frozen_string_literal: true

# A named set of statuses a card moves through, with the outcomes it can be closed with. Owned by
# one organisation; a personal workflow is simply one owned by a user's personal organisation. See
# ADR 0004 and the Workflows section of CONTEXT.md.
#
# A card's position is one of these statuses, recorded as the status id in `transitions.to_state`
# (see Card). Movement is free by default; a restricted workflow allows only its `allowed_moves`.
# Statuses add entry rules (roles, an assignee) and card limits. All of it is judged in one place,
# on the server — Workflow::Rules, per ADR 0003.
#
# Statuses, outcomes and workflows are archived, never destroyed, so history can still name them.
class Workflow < ApplicationRecord
  include ModelConcerns::Syncable

  strip_attributes collapse_spaces: true

  belongs_to :organisation

  # Allowed moves and roles before statuses: both point into them, and `dependent:` runs in
  # declaration order.
  has_many :allowed_moves, dependent: :destroy, inverse_of: :workflow
  has_many :roles, dependent: :destroy, inverse_of: :workflow
  has_many :stages, -> { order(:position, :id) }, dependent: :destroy, inverse_of: :workflow
  has_many :statuses, dependent: :destroy, inverse_of: :workflow
  has_many :outcomes, dependent: :destroy, inverse_of: :workflow
  has_many :project_workflows, dependent: :destroy
  has_many :projects, through: :project_workflows
  has_many :events, -> { newest_first }, class_name: 'WorkflowEvent', dependent: :destroy,
                                         inverse_of: :workflow

  # Free: any status reaches any other. Restricted: only the moves in `allowed_moves`.
  enum :movement, { free: 0, restricted: 1 }, validate: true

  scope :active, -> { where(archived_at: nil) }

  validates :name, presence: true

  def to_s = name

  # Every board in the organisation renders from its workflows, and the editor too, and both
  # listen to the organisation's board stream. Card pages render what the workflow allows in
  # their panel (Card::Actions) but deliberately do not listen to the board stream, which every
  # drop bumps; they listen to the organisation's own stream, so an edit signals that as well.
  # Edits are rare, so the card pages refetching on one costs little.
  def sync_streams(snapshot)
    organisation_id = snapshot[:organisation_id]
    return [] if organisation_id.blank?

    [Sync::Streams.for_organisation_board(organisation_id),
     Sync::Streams.for_organisation(organisation_id)]
  end

  # Where a new card on this workflow starts: the first live status in board order. With a Triage
  # status that is the Triage one, because definitions put it first; without one (Simple to-do,
  # Team kanban) it is the first column.
  def entry_status = statuses.active.in_board_order.first

  # The categories a card in each category falls back through when it changes workflow and this
  # one has none of its own: the prototype's mapStatus.
  CATEGORY_FALLBACKS = {
    'triage' => %w[triage not_started in_progress],
    'not_started' => %w[not_started triage in_progress],
    'in_progress' => %w[in_progress not_started],
    'waiting' => %w[waiting in_progress not_started],
    'done' => %w[done]
  }.freeze

  # Where a card in `status` (of any workflow) lands on this one when nobody picks: the first live
  # status of its category, else of the nearest category, and the last Done for a Done card — the
  # end of the workflow, not the end of its first stage. The entry status when nothing matches.
  # Every system move between workflows uses it, and every picker preselects it.
  def status_matching(status, live: statuses.active.in_board_order.to_a)
    CATEGORY_FALLBACKS.fetch(status&.category, []).each do |category|
      hits = live.select { it.category == category }
      return category == 'done' ? hits.last : hits.first if hits.any?
    end
    live.first
  end

  # Builds a workflow for the organisation from one of Workflow::Template's definitions.
  def self.create_from_template!(key, organisation:, organisation_default: false)
    Workflow::Template.fetch(key).create_for!(organisation:, organisation_default:)
  end
end
