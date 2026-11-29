# frozen_string_literal: true

# A member of an organisation holding one of a workflow's roles. Keyed on the membership rather
# than the user, so holding a role is always holding it *in* an organisation, and leaving the
# organisation drops the role with it (the foreign key cascades).
#
# Syncable on the organisation's board stream: gaining or losing a role changes which moves the
# holder's board renders, so their open board has to refetch — ADR 0003.
class RoleHolder < ApplicationRecord
  include ModelConcerns::Syncable

  belongs_to :role
  belongs_to :organisation_membership

  validates :organisation_membership_id, uniqueness: { scope: :role_id }

  def sync_streams(_snapshot)
    organisation_id = organisation_membership&.organisation_id
    organisation_id ? [Sync::Streams.for_organisation_board(organisation_id)] : []
  end
end
