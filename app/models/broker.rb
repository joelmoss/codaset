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
    # Replay ids and rate limits. Production's Rails.cache is Solid Cache, shared by every
    # container. Tests get a real store of their own, because the test environment's Rails.cache
    # is a null store, which would make every proof look fresh and every limit unreachable.
    def cache = @cache ||= Rails.env.test? ? ActiveSupport::Cache::MemoryStore.new : Rails.cache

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
