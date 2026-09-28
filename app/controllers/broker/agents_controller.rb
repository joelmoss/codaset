# frozen_string_literal: true

module Broker
  # A remote workroom's agent: enrol with a one-time code and a key it generated after the
  # machine was derived (bound to its workroom ID), then ask for installation tokens whenever git
  # needs one, signed with that key.
  class AgentsController < BaseController
    rate_limit to: 10, within: 10.minutes, only: :enrol, store: Broker.rate_limit_store,
               with: RATE_LIMITED
    rate_limit to: 120, within: 1.hour, only: :token, by: -> { proof.thumbprint },
               store: Broker.rate_limit_store, with: RATE_LIMITED

    def enrol
      if WorkroomGrant.exists?(agent_jwk_thumbprint: proof.thumbprint)
        raise Refusal.new(:invalid_request, 'This key is already enrolled')
      end

      grant = Grants.enrol!(code: params[:code], workroom_id: params[:workroom_id], proof:)
      render json: { grant_id: grant.id, repository_id: grant.repository_id }, status: :created
    end

    def token
      minted = Access.mint!(current_grant)
      render json: { token: minted.token, expires_at: minted.expires_at.iso8601 }
    end
  end
end
