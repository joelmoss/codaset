# frozen_string_literal: true

# Public clients only. No endpoint here authenticates via ambient browser cookies.
class Oauth::ProviderController < ActionController::API
  wrap_parameters false
  before_action :no_store
  before_action :require_form, only: %i[token revoke]
  rate_limit to: 20, within: 1.hour, only: :register, with: -> { head :too_many_requests }
  rate_limit to: 120, within: 1.minute, only: %i[token revoke], name: 'exchange',
             with: -> { head :too_many_requests }

  rescue_from Oauth::InvalidRequest, ActionDispatch::Http::Parameters::ParseError do
    render json: { error: 'invalid_request' }, status: :bad_request
  end

  def metadata
    render json: {
      issuer:, authorization_endpoint: "#{issuer}/oauth/authorize",
      token_endpoint: "#{issuer}/oauth/token", registration_endpoint: "#{issuer}/oauth/register",
      revocation_endpoint: "#{issuer}/oauth/revoke", response_types_supported: ['code'],
      grant_types_supported: Oauth::GRANT_TYPES, scopes_supported: Oauth::SCOPES,
      token_endpoint_auth_methods_supported: ['none'],
      revocation_endpoint_auth_methods_supported: ['none'],
      code_challenge_methods_supported: ['S256']
    }
  end

  def resource
    render json: { resource: "#{issuer}/mcp", authorization_servers: [issuer],
                   bearer_methods_supported: ['header'], scopes_supported: Oauth::SCOPES }
  end

  def register
    return head :not_found if PrivateAccess.current && !PrivateAccess.current.enabled?
    return head :unsupported_media_type if request.media_type != 'application/json'

    data = request.request_parameters
    callbacks = data['redirect_uris']
    if !callbacks.is_a?(Array) || !(1..10).cover?(callbacks.size) ||
       !callbacks.all? { Oauth.valid_callback?(it) }
      return render json: { error: 'invalid_redirect_uri' }, status: :bad_request
    end

    name = data.fetch('client_name', 'MCP client')
    grants = data.fetch('grant_types', Oauth::GRANT_TYPES)
    scope = data.fetch('scope', Oauth::SCOPES.join(' '))
    if !valid_client?(data, name, grants, scope)
      return render json: { error: 'invalid_client_metadata' }, status: :bad_request
    end

    app = Doorkeeper::Application.create!(name:, redirect_uri: callbacks.join("\n"),
                                          scopes: scope, confidential: false)
    render json: { client_id: app.uid, client_name: app.name, redirect_uris: callbacks,
                   scope:, grant_types: Oauth::GRANT_TYPES, response_types: ['code'],
                   token_endpoint_auth_method: 'none' }, status: :created
  end

  def token
    if PrivateAccess.current && !PrivateAccess.current.enabled?
      return render json: { error: 'temporarily_unavailable' }, status: :service_unavailable
    end

    result = Oauth::Exchange.new(request).issue
    render json: result.body, status: result.status
  end

  def revoke
    Oauth::Exchange.new(request).revoke
    head :ok
  end

  private

    def issuer = Oauth.issuer(request)

    def require_form
      raise Oauth::InvalidRequest if request.media_type != 'application/x-www-form-urlencoded'
    end

    def valid_client?(data, name, grants, scope)
      name.is_a?(String) && name.present? && name.size <= 100 && !name.match?(/[[:cntrl:]]/) &&
        data.fetch('token_endpoint_auth_method', 'none') == 'none' &&
        data.fetch('response_types', ['code']) == ['code'] &&
        grants.is_a?(Array) && grants.include?('authorization_code') &&
        (grants - Oauth::GRANT_TYPES).empty? && scope.is_a?(String) &&
        scope.split.include?('read') && (scope.split - Oauth::SCOPES).empty?
    end
end
