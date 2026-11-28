# frozen_string_literal: true

# A user's place in an organisation. `admin` is the membership's level (ADR 0004): admins manage
# the organisation's workflows, who holds their roles and linked-copy updates — see
# Organisation#manages_workflows?.
#
# Whoever creates an organisation joins it as its admin, by construction: the membership that
# pairs a user with an organisation they created is made an admin as it is created, however it is
# created. Everyone else joins as a member.
class OrganisationMembership < ApplicationRecord
  belongs_to :user
  belongs_to :organisation

  has_many :role_holders, dependent: :destroy

  validates :user_id, uniqueness: { scope: :organisation_id }

  before_create :admit_creator_as_admin

  private

    def admit_creator_as_admin
      self.admin = true if organisation&.creator_id == user_id
    end
end
