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

  COLOURS = %w[grey slate blue teal green amber orange red pink purple].freeze

  belongs_to :workflow
  belongs_to :stage, optional: true

  scope :active, -> { where(archived_at: nil) }

  # Left to right on the board. Status order is free (ADR 0004): the workflow sets it, and neither
  # category nor stage overrides it. A stage groups whichever of its statuses sit side by side.
  scope :in_board_order, -> { order(:position, :id) }

  validates :name, presence: true
  validates :colour, inclusion: { in: COLOURS }
  validates :position, presence: true, numericality: { only_integer: true }
  validate :stage_belongs_to_workflow

  def archived? = archived_at.present?
  def to_s = name

  # "Build · Doing" in a staged workflow, so two statuses with the same name in different stages
  # can be told apart; just the name otherwise.
  def label = Status.label_for(name:, stage_name: stage&.name)

  # One definition of the format, shared with lists that select the two names as aliases rather
  # than loading the rows — see Card#status_label.
  def self.label_for(name:, stage_name:) = stage_name ? "#{stage_name} · #{name}" : name

  private

    def stage_belongs_to_workflow
      return if stage.nil? || stage.workflow_id == workflow_id

      errors.add(:stage, :invalid)
    end
end
