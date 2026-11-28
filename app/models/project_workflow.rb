# frozen_string_literal: true

# A workflow a project uses (ADR 0004). A project uses one or more, its default among them; each
# card in the project is on exactly one, implied by its status. Written only by the Projects::*
# commands, which move a workflow's cards before a project stops using it.
class ProjectWorkflow < ApplicationRecord
  belongs_to :project
  belongs_to :workflow

  validates :workflow_id, uniqueness: { scope: :project_id }
  validate :workflow_belongs_to_organisation

  private

    def workflow_belongs_to_organisation
      return if workflow.nil? || project.nil? || workflow.organisation_id == project.organisation_id

      errors.add(:workflow, :organisation_mismatch)
    end
end
