# frozen_string_literal: true

# A named place in a workflow where a card sits. A card's status is its position: its most recent
# transition names the status by id in `to_state` (see Card).
#
# Every status belongs to one of five fixed categories, which is how Codaset understands a status
# whatever it is called. The category drives behaviour; `position` drives the left-to-right order
# on the board, because status order is free (ADR 0004).
#
# Archived, never destroyed: history rows name statuses by id, so a destroyed status would blank its
# name out of every timeline that passed through it.
class Status < ApplicationRecord
  strip_attributes collapse_spaces: true

  # Integer-backed in this order on purpose: it is the order categories are listed in everywhere.
  enum :category, { triage: 0, not_started: 1, in_progress: 2, waiting: 3, done: 4 },
       validate: true

  # The colour a status takes when its definition names none, by category.
  DEFAULT_COLOURS = {
    triage: 'grey', not_started: 'blue', in_progress: 'amber', waiting: 'purple', done: 'green'
  }.freeze

  # How each category reads, and what it does, in the editor.
  def self.human_category(category) = I18n.t(category, scope: 'statuses.categories')

  COLOURS = %w[grey slate blue teal green amber orange red pink purple].freeze

  belongs_to :workflow
  belongs_to :stage, optional: true

  # A status inserted inside a command is invisible to every other connection until it commits, so
  # it is held already; a bulk move that sends cards to one it just created (a linked copy's update,
  # a template sync) is no inversion of the lock order (LockOrder).
  after_create { LockOrder.current&.created!(self) }

  # Close-on-arrival: every card a person moves here is closed with this outcome (see
  # Card#transition_to!). One of the workflow's own live outcomes.
  belongs_to :closes_with_outcome, class_name: 'Outcome', optional: true, inverse_of: false

  # The outcome a card a person moves here is closed with, or nil when it stays open.
  def arrival_outcome = closes_with_outcome&.archived_at.nil? ? closes_with_outcome : nil

  # Entry rules: the roles a card may be moved in by (none means anybody), and whether it needs an
  # assignee first. A card limit counts one project's open cards, and warns or, with
  # `card_limit_blocks`, refuses a move past it. Judged by Workflow::Rules.
  has_many :status_roles, dependent: :destroy
  has_many :roles, through: :status_roles

  scope :active, -> { where(archived_at: nil) }

  # Statuses whose card limit refuses a move past it — the only ones a card page's panel can show
  # refused for being full, so the only ones whose occupancy is signalled (Card::OccupancySignals).
  scope :limit_blocks, -> { where.not(card_limit: nil).where(card_limit_blocks: true) }

  # Left to right on the board. Status order is free (ADR 0004): the workflow sets it, and neither
  # category nor stage overrides it. A stage groups whichever of its statuses sit side by side.
  scope :in_board_order, -> { order(:position, :id) }

  validates :name, presence: true
  validates :colour, inclusion: { in: COLOURS }
  validates :position, presence: true, numericality: { only_integer: true }
  validates :card_limit, numericality: { only_integer: true, greater_than: 0 }, allow_nil: true
  validate :stage_belongs_to_workflow
  validate :final_only_when_done
  validate :closes_with_outcome_belongs_to_workflow

  def archived? = archived_at.present?
  def to_s = name

  # "Build · Doing" in a staged workflow, so two statuses with the same name in different stages
  # can be told apart; just the name otherwise.
  def label = Status.label_for(name:, stage_name: stage&.name)

  # One definition of the format, shared with lists that select the two names as aliases rather
  # than loading the rows — see Card#status_label.
  def self.label_for(name:, stage_name:) = stage_name ? "#{stage_name} · #{name}" : name

  private

    # A final status is a Done one that means the card has finished the workflow (ADR 0004).
    def final_only_when_done
      errors.add(:final, :not_done) if final? && !done?
    end

    def closes_with_outcome_belongs_to_workflow
      return if closes_with_outcome.nil? || closes_with_outcome.workflow_id == workflow_id

      errors.add(:closes_with_outcome, :invalid)
    end

    def stage_belongs_to_workflow
      return if stage.nil? || stage.workflow_id == workflow_id

      errors.add(:stage, :invalid)
    end
end
