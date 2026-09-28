# frozen_string_literal: true

# The Workroom credential broker (joelmoss/workroom#250, codaset#40).
#
# Workroom's remote workrooms push to GitHub while the user's laptop is closed. The broker holds
# each user's GitHub App user token (refreshed server-side) and mints one-hour installation tokens
# narrowed to one repository for the agent on the remote machine. Macs and agents never hold a
# long-lived GitHub credential: they sign each request with their own P-256 key (see
# `Broker::Proof`).
#
# This module holds the broker's shared plumbing: its cache and the secrets it cannot run without.
module Broker
  # The secrets the broker needs, by the name it reports when one is missing. Values come from
  # `config.x.github_app` (tests) or the `github_app` credentials, and Active Record Encryption's
  # own configuration.
  GITHUB_APP_SECRETS = %i[app_id client_id client_secret private_key slug].freeze
  ENCRYPTION_SECRETS = %i[primary_key deterministic_key key_derivation_salt].freeze

  class MissingSecret < StandardError
    attr_reader :names

    def initialize(names)
      @names = names
      super("broker secrets missing: #{names.join(', ')}")
    end
  end

  class << self
    # Replay ids, rate limits, sign-in attempts and loopback codes. In production a Solid Cache
    # store of its own (same table as Rails.cache, `broker` namespace) whose errors raise: Rails'
    # cache stores swallow failures and answer "not written", which a replay check would read as
    # a replay, and the broker must fail closed with a 503 instead (eng D24). Development shares
    # the memory store; tests get a real store because the test Rails.cache is a null store.
    def cache
      @cache ||= if Rails.env.production?
                   ActiveSupport::Cache::SolidCacheStore.new(
                     namespace: 'broker', error_handler: ->(exception:, **) { raise exception }
                   )
                 elsif Rails.env.test? then ActiveSupport::Cache::MemoryStore.new
                 else
                   Rails.cache
                 end
    end

    # Rate-limit counters (eng D12). Production's Rails.cache is Solid Cache, shared by every
    # container, and it swallows its own errors, so a failing store lets requests through: limits
    # fail open, where the replay store fails closed.
    def rate_limit_store = @rate_limit_store ||= Rails.env.test? ? cache : Rails.cache

    INSTALL_STATUS_LIMIT = 30

    # Counts one install-status check for the user and answers whether they are over 30 in the
    # hour, across codaset.dev and every Mac together (eng R31). Fails open like the other limits.
    def install_status_limited?(user)
      count = rate_limit_store.increment("broker:install_status:#{user.id}", 1, expires_in: 1.hour)
      count.present? && count > INSTALL_STATUS_LIMIT
    end

    def github_app
      config = Rails.configuration.x.github_app
      config = Rails.application.credentials.github_app if config.blank?
      (config || {}).to_h.symbolize_keys
    end

    # Names of the missing secrets, empty when the broker can run.
    def missing_secrets
      app = github_app
      missing = GITHUB_APP_SECRETS.select { app[it].blank? }.map { "github_app.#{it}" }
      missing + ENCRYPTION_SECRETS.reject { encryption_secret?(it) }
                                  .map { "active_record_encryption.#{it}" }
    end

    def require_secrets!
      missing = missing_secrets
      raise MissingSecret, missing if missing.any?
    end

    private

      def encryption_secret?(name)
        ActiveRecord::Encryption.config.public_send(name).present?
      rescue ActiveRecord::Encryption::Errors::Configuration
        false
      end
  end
end
