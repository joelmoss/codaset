# frozen_string_literal: true

module Workflows
  # Gives one of the workflow's roles to a member of the organisation that owns it, or takes it
  # away (ADR 0004). Holding a role is holding it *in* that organisation, so the person must be a
  # member of it; the ids come from the browser, so both are looked up within the workflow.
  #
  # Idempotent either way: giving a role twice, or taking away one never held, changes nothing
  # beyond the history entry. Taking one away destroys the row through the model, so RoleHolder
  # signals the board stream and the holder's open board refetches the moves it may now make.
  class SetRoleHolder < Command
    prop :role_id, String
    prop :user_id, String
    prop :held, _Boolean

    def self.editor_section = :roles

    # Who holds a role is each organisation's own business, linked copy or not (ADR 0004).
    def self.allowed_on_linked_copy? = true
    def self.changes_definition? = false

    def perform
      role = find_role(@role_id)
      membership = @workflow.organisation.organisation_memberships.includes(:user)
                            .find_by(user_id: @user_id) || refuse!(:holder_not_a_member)
      record(role: role.name, person: membership.user.email_address,
             variant: @held ? 'on' : 'off')

      holder = role.role_holders.find_by(organisation_membership: membership)
      if @held
        holder || role.role_holders.create!(organisation_membership: membership)
      else
        holder&.destroy!
      end
    end
  end
end
