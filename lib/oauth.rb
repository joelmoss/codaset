# frozen_string_literal: true

module Oauth
  class InvalidRequest < StandardError; end

  CLI = 'codaset-cli'
  SCOPES = %w[read cards:write comments:write].freeze
  GRANT_TYPES = %w[authorization_code refresh_token].freeze

  def self.issuer(request)
    Rails.env.production? ? 'https://codaset.app' : request.base_url
  end

  def self.resource(request, client_id)
    issuer(request) + (client_id == CLI ? '/api/v1' : '/mcp')
  end

  # Only show the origin. A client's callback path and query may contain private data.
  def self.callback_origin(redirect_uri)
    uri = URI.parse(redirect_uri)
    port = uri.port == uri.default_port ? '' : ":#{uri.port}"
    "#{uri.scheme}://#{uri.host}#{port}"
  end

  def self.loopback?(uri)
    uri.scheme == 'http' && %w[127.0.0.1 ::1 localhost].include?(uri.hostname)
  end

  def self.valid_callback?(value)
    return false if !value.is_a?(String) || value.bytesize > 2048 || value.match?(/[\s\\]/)

    uri = URI.parse(value)
    uri.is_a?(URI::HTTP) && uri.host.present? && !uri.userinfo && !uri.fragment &&
      (uri.scheme == 'https' || loopback?(uri)) && (1..65_535).cover?(uri.port) &&
      URI.decode_www_form(uri.query.to_s).none? { |key, _| %w[code state error iss].include?(key) }
  rescue URI::InvalidURIError, ArgumentError
    false
  end

  def self.client(uid)
    return Doorkeeper::Application.by_uid(uid) if uid != CLI

    Doorkeeper::Application.find_or_create_by!(uid: CLI) do |app|
      app.name = 'Codaset CLI'
      app.redirect_uri = 'http://127.0.0.1/callback'
      app.confidential = false
      app.scopes = SCOPES.join(' ')
    end
  end
end
