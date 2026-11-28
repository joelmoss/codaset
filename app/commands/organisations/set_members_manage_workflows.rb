# frozen_string_literal: true

module Organisations
  # Opens workflow management to every member of the organisation, or closes it to admins again
  # (ADR 0004). Only an admin may change it, whatever it is set to — otherwise a member could turn
  # it on and so make themselves a manager.
  #
  # Every workflow's editor renders whether the viewer may edit it, so the change signals each
  # workflow, and with them the organisation's board stream every open editor listens to.
  class SetMembersManageWorkflows < ApplicationCommand
    prop :organisation, ::Organisation
    prop :actor, ::User
    prop :enabled, _Boolean

    private

      def perform
        refuse!(:not_admin) if !@organisation.admin?(@actor)

        @organisation.update!(members_manage_workflows: @enabled)
        @organisation.workflows.active.each { Sync::Buffer.add(it, operation: :update) }
        @organisation
      end
  end
end
