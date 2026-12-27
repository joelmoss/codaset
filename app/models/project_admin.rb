# frozen_string_literal: true

# A member of an organisation who is an admin of one of its projects, whether or not they are an
# admin of the organisation (Project#admin?). Keyed on the membership, as a RoleHolder is, so
# leaving the organisation ends it (the foreign key cascades).
class ProjectAdmin < ApplicationRecord
  belongs_to :project
  belongs_to :organisation_membership

  validates :organisation_membership_id, uniqueness: { scope: :project_id }
  validate :membership_is_of_the_projects_organisation

  scope :held_by, lambda { |user|
    joins(:organisation_membership).where(organisation_memberships: { user_id: user&.id })
  }

  private

    def membership_is_of_the_projects_organisation
      return if organisation_membership&.organisation_id == project&.organisation_id

      errors.add(:organisation_membership, :invalid)
    end
end
