# frozen_string_literal: true

# Suspends every live grant of a user whose GitHub access has died (eng D22): their user token
# answers 401 or their refresh token is rejected, so no re-check can pass until they sign in again.
# Suspension marks the grants' tokens for revocation.
#
# Carries the identity's token generation from when the failure was seen. A sign-in or refresh
# since then bumps it, and the job stops (CEO X2): the user already repaired their access. It is
# re-read under each grant's lock, so a sign-in that lands mid-run stops the rest of the run.
# Grant locks are taken in ID order, the broker's lock order.
class SuspendUserGrantsJob < ApplicationJob
  queue_as :default

  def perform(user_id, generation)
    identity = GithubIdentity.find_by(user_id:)
    return if identity.nil?

    WorkroomGrant.where(user_id:, state: 'live').order(:id).find_each do |grant|
      stale = grant.with_lock do
        next true if identity.reload.token_generation != generation

        grant.transition!('suspended', 'sign_in') if grant.live?
        false
      end
      break if stale
    end
  end
end
