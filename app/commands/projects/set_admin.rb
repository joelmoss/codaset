# frozen_string_literal: true

module Projects
  # Makes a member of the project's organisation an admin of the project, or stops them being one.
  # Any admin of the project may, which every admin of its organisation is (Project#admin?). So
  # there is no last one to keep: a project whose own admins all go still has the organisation's.
  #
  # It changes nothing about who is an admin of the organisation, and being one is not changed here.
  #
  # The user's id comes from the browser, so it is looked up among the organisation's members. The
  # project is locked, so two people promoting somebody at once take turns. Idempotent either way.
  class SetAdmin < ApplicationCommand
    prop :project, ::Project
    prop :actor, ::User
    prop :user_id, String
    prop :admin, _Boolean

    private

      def perform
        lock_in_order!(projects: [@project])
        refuse!(:not_project_admin) if !@project.admin?(@actor)

        membership = @project.organisation.organisation_memberships.find_by(user_id: @user_id) ||
                     refuse!(:member_missing)
        held = @project.project_admins.find_by(organisation_membership: membership)
        if @admin
          held || @project.project_admins.create!(organisation_membership: membership)
        else
          held&.destroy!
        end
        # The project's open pages offer its settings to whoever has some.
        Sync::Buffer.add(@project, operation: :update)
        membership
      end
  end
end
