# frozen_string_literal: true

# A user's place in an organisation. `admin` is the membership's level (ADR 0004): admins manage
# the organisation's workflows, who holds their roles and linked-copy updates — see
# Organisation#manages_workflows?.
#
# Whoever creates an organisation joins it as its admin, by construction: the membership that
# pairs a user with an organisation they created is made an admin as it is created, however it is
# created. Everyone else joins as a member.
class OrganisationMembership < ApplicationRecord
  include ModelConcerns::Syncable

  belongs_to :user
  belongs_to :organisation

  has_many :role_holders, dependent: :destroy
  has_many :project_admins, dependent: :destroy

  validates :user_id, uniqueness: { scope: :organisation_id }

  before_create :admit_creator_as_admin

  # A viewer joining or leaving a team cannot rely on that team's stream. Their personal board
  # is always subscribed, so it can prompt a refetch and a fresh set of subscriptions.
  def sync_streams(snapshot)
    sides = [snapshot.before, snapshot.after].compact
    users = sides.filter_map { it['user_id'] }.uniq
    personal = Organisation.where(personal: true, creator_id: users).pluck(:id)
    teams = sides.filter_map { it['organisation_id'] }.uniq
    boards = (personal | teams).map { Sync::Streams.for_organisation_board(it) }
    boards | teams.map do |id|
      Sync::Streams.for_organisation(id)
    end
  end

  private

    def admit_creator_as_admin
      self.admin = true if organisation&.creator_id == user_id
    end
end
