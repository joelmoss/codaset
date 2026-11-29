# frozen_string_literal: true

module Workflows
  # Removes a role by archiving it, like the workflow's other parts. Its holders and the statuses
  # naming it keep their rows, but an archived role admits nobody, so a status that named only this
  # role lets anybody move cards in again (Workflow::Rules) — which the command warns about.
  class RemoveRole < Command
    prop :role_id, String

    def self.editor_section = :roles

    def perform
      role = find_role(@role_id)
      record(role: role.name)
      opened = statuses_opened_by_removing(role)
      role.update!(archived_at: Time.current)
      opened.each { warn!(:status_admits_anybody, status: it.name) }
      role
    end

    private

      # The live statuses whose only live role is this one.
      def statuses_opened_by_removing(role)
        @workflow.statuses.active.joins(:status_roles).where(status_roles: { role: })
                 .select { it.roles.active.where.not(id: role.id).none? }
      end
  end
end
