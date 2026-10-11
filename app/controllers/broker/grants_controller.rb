# frozen_string_literal: true

module Broker
  # The Mac's grant endpoints: create a grant (and its enrolment code) for a new remote workroom,
  # cancel one when the workroom is destroyed, and check a repository's install status. All signed
  # with a registered device's key.
  class GrantsController < BaseController
    # Named, because Rails keys a limit by controller and `by` alone: a second limit here would
    # otherwise count into the same counter per device.
    rate_limit to: 60, within: 1.hour, only: :create, by: -> { proof.thumbprint }, name: 'create',
               store: Broker.rate_limit_store, with: RATE_LIMITED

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

    # 30 checks an hour per user, shared with the web check on /workroom/account (eng R31).
    def install_status
      raise Refusal, :rate_limited if Broker.install_status_limited?(current_device.user)

      result = InstallStatus.check(user: current_device.user, full_name: params[:repository])
      render json: { status: result.status, repository: result.repository,
                     requested_at: result.requested_at&.iso8601 }
    end
  end
end
