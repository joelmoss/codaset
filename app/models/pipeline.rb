# frozen_string_literal: true

# One named, ordered stage of a project's workflow — `plan`, `dev`, `qa`. A card's position is a
# pipeline plus a lane, and the lanes are fixed (see Card::LANE_GRAPH); the pipelines are data, so
# each project shapes its own sequence.
#
#   created ──▶ ACTIVE ──── delete ────▶ drain every card to triage ──▶ ARCHIVED
#                │  in the index, the form                                 │
#                │  and the board. Cards may enter.                        │  invisible
#                │                                                         │  everywhere.
#                └─────────────────────────────────────────────────────────┘  Row kept so
#                                                                              history keeps
#                                                                              its name.
#
# Delete is always drain-then-archive, so no archived pipeline ever holds a card — which is what
# stops one being a place a card can get stuck with no way out.
#
# **Nothing is ever destroyed.** `transitions.pipeline_id` nullifies on delete, so destroying a row
# would blank the name out of every historical timeline that ever passed through it — one person
# moving one card, wiping a word out of everyone's audit trail. An archived pipeline with no cards
# is already invisible on every surface, so the row costs nothing and keeps history readable.
# `Project#destroy` is the one exception, and it takes the history hit knowingly.
class Pipeline < ApplicationRecord
  include ModelConcerns::Syncable

  strip_attributes collapse_spaces: true

  # The built-in sequence. Copied onto every new project, and materialised once as the system set
  # (`project_id IS NULL`) that cards without a project use.
  DEFAULT_NAMES = %w[plan dev qa deploy:staging deploy:production].freeze

  belongs_to :project, optional: true

  # No `has_many :transitions`. History rows outlive the pipeline by design, and declaring the
  # association would invite a `dependent:` that either destroys history or blocks the archive.
  scope :active, -> { where(archived_at: nil) }
  scope :system, -> { where(project_id: nil) }
  scope :for_project, ->(id) { id ? where(project_id: id) : system }
  scope :in_order, -> { order(:position, :id) }

  # Scoped to `active` to match the partial unique index, which deliberately permits reusing the
  # name of an archived pipeline. An unconditional uniqueness validation would search archived rows
  # and reject exactly the reuse the index exists to allow.
  validates :name, presence: true,
                   uniqueness: { scope: :project_id, conditions: -> { active } }
  validates :position, presence: true, numericality: { only_integer: true }
  validate :system_pipelines_are_immutable, on: :update

  def system? = project_id.nil?
  def archived? = archived_at.present?
  def to_s = name

  # Cards whose CURRENT position is this pipeline. History is not included: a card that passed
  # through and left does not hold it open.
  # "This pipeline, any lane" is a different question from "this position", and stays its own
  # interface rather than becoming a Position with the lane left out — see
  # docs/adr/0001-position-is-always-whole.md. What it shares with `Card.at` is the join, which
  # lives on Transition.
  def cards_here = Card.joins(:transitions).merge(Transition.in_pipelines(id))

  def card_count = self.class.card_counts_for([id]).fetch(id, 0)

  # One grouped query for many pipelines, rather than a COUNT each. Prefer it wherever more than
  # one pipeline is being asked about.
  def self.card_counts_for(ids) = Transition.in_pipelines(ids).group(:pipeline_id).count

  # Deleting a pipeline empties it first, so an archived one never holds a card.
  #
  # One transaction: either every card reaches triage and the pipeline archives, or nothing moved.
  # `record_transition!` rather than the attributes API because this is cleanup after a decision
  # the user already made — a paused card cannot reach triage through the graph, and a closed one
  # is blocked by validation, and neither should be able to pin a pipeline in place permanently.
  #
  # Ids are collected up front: the relation filters on `most_recent`, which each write changes, so
  # iterating it live would skip rows as they leave the set underneath the cursor.
  def drain_and_archive!(actor: nil)
    # Match board reorders: pipeline first, then cards. Taking this lock only in update! below
    # would deadlock with a reorder holding the pipeline while waiting for a card being drained.
    with_lock('FOR NO KEY UPDATE') do
      ids = cards_here.pluck(:id)
      metadata = { actor_id: actor&.id, source: 'pipeline_drain' }
      Card.where(id: ids).find_each { it.record_transition!('triage', pipeline_id: nil, metadata:) }

      update!(archived_at: Time.current)
    end
  end

  # A pipeline's name is rendered by every board column heading and every card badge in its
  # project, so a rename makes all of those stale. It rides the project's own stream rather than
  # taking one of its own: the blast radius is identical (everything showing this project), and
  # the pages that render pipeline names already subscribe to it.
  #
  # System pipelines have no project and are immutable, so they never signal.
  def sync_streams(before:, after: nil)
    project_id = after&.dig('project_id') || before['project_id']
    return [] if project_id.blank?

    [Sync::Streams.for_project(project_id)]
  end

  private

    # The system set is the fallback every project-less card depends on, and every project's copy
    # is seeded from it. Editing one would silently re-shape workflows nobody asked to change.
    # Create-only, so the seed and each project's copy still work.
    def system_pipelines_are_immutable
      return if !system?

      errors.add(:base, :system_pipeline_immutable)
    end
end
