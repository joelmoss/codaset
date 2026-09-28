# frozen_string_literal: true

# A Codaset user's GitHub account, as seen by the Workroom GitHub App, and the App user token the
# broker holds for them.
#
# GitHub App user tokens last 8 hours and their refresh tokens 6 months, and a refresh token works
# once: refreshing invalidates both the old access token and the old refresh token. So a refresh
# must be single-flight (`GithubApp.user_token_for` holds this row's lock) and every successful
# refresh or sign-in bumps `token_generation`, which lets a queued suspension notice that the user
# has signed in since it was enqueued.
class GithubIdentity < ApplicationRecord
  # Refresh this long before GitHub's expiry, so a token is never used in its last minutes.
  REFRESH_MARGIN = 5.minutes

  belongs_to :user

  encrypts :access_token, :refresh_token

  validates :github_user_id, :login, presence: true
  validates :github_user_id, uniqueness: true

  def access_token_fresh?
    access_token.present? && access_token_expires_at.present? &&
      access_token_expires_at > REFRESH_MARGIN.from_now
  end

  def refresh_token_usable?
    refresh_token.present? &&
      (refresh_token_expires_at.nil? || refresh_token_expires_at.future?)
  end

  # Stores a token pair from GitHub's token endpoint and bumps the generation. Callers hold the
  # row lock.
  def store_tokens!(payload, now: Time.current)
    update!(
      access_token: payload.fetch(:access_token),
      access_token_expires_at: expiry(payload[:expires_in], now),
      refresh_token: payload[:refresh_token],
      refresh_token_expires_at: expiry(payload[:refresh_token_expires_in], now),
      token_generation: token_generation + 1
    )
  end

  private

    def expiry(seconds, now) = seconds.present? ? now + seconds.to_i.seconds : nil
end
