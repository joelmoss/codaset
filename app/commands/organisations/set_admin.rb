# frozen_string_literal: true

module Organisations
  # Makes a member of the organisation an admin, or stops them being one (ADR 0004). Only an admin
  # may, and the organisation must always keep one: an organisation without an admin could never
  # manage its workflows again, so the last admin cannot demote themselves.
  #
  # A personal organisation has nobody to promote, and its user is always its admin — derived,
  # not stored (Organisation#admin?) — so it is refused there whatever is asked.
  #
  # The organisation row is locked first, so two admins demoting each other at once take turns,
  # and the second finds itself the last. The user's id comes from the browser, so it is looked
  # up among the organisation's members. Idempotent either way.
  #
  # Every workflow editor renders whether the viewer may edit it, so the change signals each of
  # the organisation's workflows, and the person promoted or demoted sees it on their open pages.
  class SetAdmin < ApplicationCommand
    prop :organisation, ::Organisation
    prop :actor, ::User
    prop :user_id, String
    prop :admin, _Boolean

    private

      def perform
        refuse!(:personal_organisation) if @organisation.personal?
        @organisation.lock! # rubocop:disable Codaset/LockOutsideLockOrder -- outside the card order; nothing after it takes a lock in that order
        refuse!(:not_admin) if !@organisation.admin?(@actor)

        membership = @organisation.organisation_memberships.find_by(user_id: @user_id) ||
                     refuse!(:member_missing)
        refuse!(:last_admin) if last_admin?(membership)

        membership.update!(admin: @admin)
        @organisation.workflows.active.each { Sync::Buffer.add(it, operation: :update) }
        membership
      end

      def last_admin?(membership)
        !@admin && membership.admin? &&
          @organisation.organisation_memberships.where(admin: true).one?
      end
  end
end
