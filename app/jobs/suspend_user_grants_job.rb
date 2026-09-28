# frozen_string_literal: true

# Suspends every live grant of a user whose GitHub access has died (eng D22): their user token
# answers 401 or their refresh token is rejected, so no re-check can pass until they sign in again.
# Suspension marks the grants' tokens for revocation.
#
# Carries the identity's token generation from when the failure was seen. A sign-in or refresh
# since then bumps it, and the job does nothing (CEO X2): the user already repaired their access.
# Grant locks are taken in ID order, the broker's lock order.
class SuspendUserGrantsJob < ApplicationJob
  queue_as :default

  def perform(user_id, generation)
    identity = GithubIdentity.find_by(user_id:)
    return if identity.nil? || identity.token_generation != generation

    WorkroomGrant.where(user_id:, state: 'live').order(:id).find_each do |grant|
      grant.with_lock do
        grant.transition!('suspended', 'sign_in') if grant.live?
      end
    end
  end
end
