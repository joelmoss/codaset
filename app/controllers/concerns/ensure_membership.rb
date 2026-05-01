# frozen_string_literal: true

module ControllerConcerns::EnsureMembership
  extend ActiveSupport::Concern

  included do
    before_action :ensure_organisation_membership
  end

  class_methods do
    def allow_without_membership(**)
      skip_before_action(:ensure_organisation_membership, **)
    end
  end

  private

    def ensure_organisation_membership
      return if Current.user.nil?
      return if Current.user.organisation_memberships.exists?

      redirect_to new_organisation_path
    end
end
