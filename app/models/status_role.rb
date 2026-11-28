# frozen_string_literal: true

# A role a status admits cards from: one of its entry rules. A status with none admits anybody.
class StatusRole < ApplicationRecord
  belongs_to :status
  belongs_to :role

  validates :role_id, uniqueness: { scope: :status_id }
  validate :role_belongs_to_status_workflow

  private

    def role_belongs_to_status_workflow
      return if status.nil? || role.nil? || role.workflow_id == status.workflow_id

      errors.add(:role, :invalid)
    end
end
