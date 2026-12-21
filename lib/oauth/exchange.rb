# frozen_string_literal: true

class Oauth::Exchange
  def initialize(request)
    @fields = request.request_parameters.symbolize_keys
    if request.authorization.present? || @fields.key?(:client_secret) ||
       !@fields.values.all? { it.is_a?(String) && it.exclude?("\0") }
      raise Oauth::InvalidRequest
    end

    @client = Doorkeeper::OAuth::Client.find(@fields[:client_id])
    @resource = Oauth.resource(request, @fields[:client_id])
  end

  def issue
    return error('invalid_client') if !@client
    return error('invalid_target') if @fields.fetch(:resource, @resource) != @resource

    case @fields[:grant_type]
    when 'authorization_code' then exchange_code
    when 'refresh_token' then refresh
    else error('unsupported_grant_type')
    end
  rescue Doorkeeper::Errors::InvalidGrantReuse
    @grant&.revoke!
    error('invalid_grant')
  end

  def revoke
    raw = @fields[:token].presence || raise(Oauth::InvalidRequest)
    token = Doorkeeper::AccessToken.by_refresh_token(raw) || Doorkeeper::AccessToken.by_token(raw)
    return if !token || @client&.id != token.application_id

    Oauth::Grant.active.find_by(id: token.resource_owner_id, resource: @resource)&.revoke!
  end

  private

    def bound?(credential)
      return false if !credential || credential.application_id != @client.id

      @grant = Oauth::Grant.for_credential(credential, @resource)
    end

    def exchange_code
      code = Doorkeeper::AccessGrant.by_token(@fields[:code]) if @fields[:code].present?
      if !bound?(code) || code.redirect_uri != @fields[:redirect_uri] ||
         !@fields[:code_verifier]&.match?(/\A[A-Za-z0-9._~-]{43,128}\z/)
        return error('invalid_grant')
      end

      # Doorkeeper catches concurrent reuse under lock, but an already spent code fails
      # validation before that lock. Only retire the connection for a matching verifier.
      if code.revoked?
        challenge = Doorkeeper::AccessGrant.generate_code_challenge(@fields[:code_verifier])
        if ActiveSupport::SecurityUtils.secure_compare(code.code_challenge, challenge)
          @grant.revoke!
        end
        return error('invalid_grant')
      end

      Doorkeeper::OAuth::AuthorizationCodeRequest.new(Doorkeeper.config, code, @client,
                                                      @fields).authorize
    end

    def refresh
      raw = @fields[:refresh_token]
      token = Doorkeeper::AccessToken.by_refresh_token(raw) if raw.present?
      return error('invalid_grant') if !bound?(token)

      # Reuse after rotation retires the whole installation, not the user's other clients.
      if token.revoked? || token.created_at < 30.days.ago
        @grant.revoke!
        return error('invalid_grant')
      end
      return error('invalid_scope') if @fields[:scope]&.split&.exclude?('read')

      credentials = Doorkeeper::OAuth::Client::Credentials.new(@client.uid, nil)
      Doorkeeper::OAuth::RefreshTokenRequest.new(Doorkeeper.config, token, credentials,
                                                 @fields).authorize
    end

    def error(name) = Doorkeeper::OAuth::ErrorResponse.new(name: name.to_sym)
end
