# frozen_string_literal: true

# An optional named group of statuses within a workflow, such as Plan, Build or Release. A stage
# only groups: it is never a position, and a card is never "in" a stage except through its status.
class Stage < ApplicationRecord
  strip_attributes collapse_spaces: true

  belongs_to :workflow
  has_many :statuses, dependent: :nullify

  validates :name, presence: true
  validates :position, presence: true, numericality: { only_integer: true }

  def to_s = name
end
