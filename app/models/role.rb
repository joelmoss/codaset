# frozen_string_literal: true

# A named responsibility a workflow defines, such as Legal or Approver (ADR 0004). The workflow
# owns the role, so it travels with the workflow; who holds it is each organisation's business —
# see RoleHolder. A status that names roles admits cards only from people holding one of them.
#
# Archived, never destroyed, like the workflow's other parts.
class Role < ApplicationRecord
  strip_attributes collapse_spaces: true

  belongs_to :workflow
  has_many :status_roles, dependent: :destroy
  has_many :role_holders, dependent: :destroy

  scope :active, -> { where(archived_at: nil) }
  scope :in_order, -> { order(:position, :id) }

  validates :name, presence: true
  validates :position, presence: true, numericality: { only_integer: true }

  def to_s = name
end
