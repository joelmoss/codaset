# frozen_string_literal: true

module Broker
  # A typed broker refusal, rendered as `{ error: code, message:, ... }` with its HTTP status. The
  # Mac and the agent switch on `code` (workroom#251), so codes are a contract.
  class Refusal < StandardError
    STATUSES = {
      invalid_request: :bad_request,
      invalid_code: :unauthorized,
      unknown_key: :unauthorized,
      sign_in_required: :forbidden,
      no_push_access: :forbidden,
      no_read_access: :forbidden,
      ip_allow_list: :forbidden,
      app_not_installed: :conflict,
      not_found: :not_found,
      grant_ended: :gone,
      rate_limited: :too_many_requests,
      github_unavailable: :service_unavailable
    }.freeze

    attr_reader :code, :details

    def initialize(code, message = code.to_s.humanize, **details)
      raise ArgumentError, "unknown refusal #{code}" if !STATUSES.key?(code)

      @code = code
      @details = details
      super(message)
    end

    def status = STATUSES.fetch(code)

    def to_h = { error: code, message: }.merge(details)

    def self.app_not_installed(full_name)
      owner = full_name.to_s.split('/').first
      new(:app_not_installed, 'The Workroom GitHub App does not cover this repository',
          install_url: Rails.application.routes.url_helpers.workroom_install_url(
            owner:, **Rails.application.config.action_mailer.default_url_options
          ))
    end
  end
end
