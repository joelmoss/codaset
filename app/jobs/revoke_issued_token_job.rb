# frozen_string_literal: true

# Revokes one issued installation token at GitHub (see IssuedToken). Sidekiq retries on failure;
# a token that expires first needs no call, and a revoked one is left alone.
class RevokeIssuedTokenJob < ApplicationJob
  queue_as :default

  def perform(issued_token_id)
    IssuedToken.find_by(id: issued_token_id)&.revoke!
  end
end
