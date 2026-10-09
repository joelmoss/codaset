# frozen_string_literal: true

module Broker
  # The Mac's grant endpoints: create a grant (and its enrolment code) for a new remote workroom,
  # cancel one when the workroom is destroyed, check a repository's install status, and get a
  # read-only token to clone a base machine. All signed with a registered device's key.
  class GrantsController < BaseController
    # Named, because Rails keys a limit by controller and `by` alone: unnamed, both would count
    # into one shared counter per device.
    rate_limit to: 60, within: 1.hour, only: :create, by: -> { proof.thumbprint }, name: 'create',
               store: Broker.rate_limit_store, with: RATE_LIMITED
    rate_limit to: 10, within: 1.hour, only: :base_clone_token, by: -> { proof.thumbprint },
               name: 'base_clone_token', store: Broker.rate_limit_store, with: RATE_LIMITED

    def create
      grant, code = Grants.create!(device: current_device, full_name: params[:repository],
                                   workroom_id: params[:workroom_id])
      render json: { grant_id: grant.id, enrolment_code: code, repository_id: grant.repository_id,
                     expires_at: grant.enrolment_code_expires_at.iso8601 }, status: :created
    end

    def destroy
      grant = Grants.cancel!(user: current_device.user, grant_id: params[:id])
      render json: { grant_id: grant.id, state: grant.state }
    end

    def base_clone_token
      token = Grants.base_clone_token!(device: current_device, full_name: params[:repository])
      render json: { token: token.token, expires_at: token.expires_at.iso8601 }
    end

    # 30 checks an hour per user, shared with the web check on /workroom/account (eng R31).
    def install_status
      raise Refusal, :rate_limited if Broker.install_status_limited?(current_device.user)

      result = InstallStatus.check(user: current_device.user, full_name: params[:repository])
      render json: { status: result.status, repository: result.repository,
                     requested_at: result.requested_at&.iso8601 }
    end
  end
end
