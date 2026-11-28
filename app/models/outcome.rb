# frozen_string_literal: true

# Why a card was closed, as its workflow defines it, marked as a success or not. Replaces the old
# fixed close reasons. Archived, never destroyed, so a closed card can always name its outcome.
class Outcome < ApplicationRecord
  strip_attributes collapse_spaces: true

  belongs_to :workflow

  scope :active, -> { where(archived_at: nil) }
  scope :in_order, -> { order(:position, :id) }

  validates :name, presence: true
  validates :position, presence: true, numericality: { only_integer: true }

  def to_s = name
end
