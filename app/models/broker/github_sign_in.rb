# frozen_string_literal: true

module Broker
  # Turns a GitHub authorization code into a signed-in Codaset user (eng D8, CEO "Workroom users
  # become Codaset users"):
  #
  #   GitHub account already linked                 -> that user
  #   no verified primary email                     -> failed(no_verified_email)
  #   email belongs to a user linked to another     -> failed(linked_elsewhere)
  #     GitHub account
  #   email belongs to an unlinked Codaset user     -> link_required: prove the address first
  #   new email                                     -> a new user (with its personal organisation)
  #
  # Signing in stores the fresh token pair, bumps the identity's token generation, and queues the
  # resumption of any grants suspended because the user's GitHub access had lapsed (eng D22).
  class GithubSignIn
    Result = Data.define(:status, :user, :login, :cause, :profile, :tokens) do
      def self.signed_in(user, login) = new(:signed_in, user, login, nil, nil, nil)

      def self.link_required(user, profile, tokens)
        new(:link_required, user, profile[:login], nil, profile, tokens)
      end

      def self.failed(cause) = new(:failed, nil, nil, cause, nil, nil)
    end

    def self.start(code:, redirect_uri:)
      tokens = GithubApp.exchange_code(code, redirect_uri:)
      profile = GithubApp.user_profile(tokens.fetch(:access_token))
      resolve(profile, tokens)
    rescue GithubApp::Unauthorized
      Result.failed(:expired)
    rescue GithubApp::Error
      Result.failed(:github_unavailable)
    end

    def self.resolve(profile, tokens)
      identity = GithubIdentity.find_by(github_user_id: profile[:id])
      return finish!(identity.user, profile, tokens) if identity
      return Result.failed(:no_verified_email) if profile[:email].blank?

      user = User.find_by(email_address: profile[:email].strip.downcase)
      return finish!(User.create!(email_address: profile[:email]), profile, tokens) if user.nil?
      return Result.failed(:linked_elsewhere) if user.github_identity

      Result.link_required(user, profile, tokens)
    end

    # Links (or refreshes) the user's GitHub identity with this token pair.
    def self.finish!(user, profile, tokens)
      GithubIdentity.transaction do
        identity = user.github_identity ||
                   user.create_github_identity!(github_user_id: profile[:id],
                                                login: profile[:login])
        identity.lock!
        identity.login = profile[:login]
        identity.store_tokens!(tokens)
        BrokerEvent.record!('sign_in', user_id: user.id, github_user_id: profile[:id])
        ActiveRecord.after_all_transactions_commit do
          ResumeSuspendedGrantsJob.perform_later(user.id, identity.token_generation)
        rescue StandardError => e
          Rails.logger.warn("[broker] resume enqueue failed for user=#{user.id}: #{e.class}")
        end
      end
      Result.signed_in(user, profile[:login])
    end
  end
end
