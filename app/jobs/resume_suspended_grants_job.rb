# frozen_string_literal: true

# After a sign-in, re-checks each grant suspended because the user's GitHub access had lapsed, and
# resumes the ones they can still push to (eng D22). A grant whose re-check fails transiently stays
# suspended; its next mint re-checks again. Grant locks are taken in ID order.
class ResumeSuspendedGrantsJob < ApplicationJob
  queue_as :default

  def perform(user_id, generation)
    identity = GithubIdentity.find_by(user_id:)
    return if identity.nil? || identity.token_generation < generation

    WorkroomGrant.where(user_id:, state: 'suspended', state_reason: 'sign_in').order(:id)
                 .find_each do |grant|
      # Outside the grant's lock, as a mint does (`Broker::Access.user_token`).
      credentials = Broker::Access.user_token(grant)
      grant.with_lock do
        next if !grant.suspended?

        Broker::Access.apply(grant, Broker::Access.recheck(grant, credentials))
      end
    end
  end
end
