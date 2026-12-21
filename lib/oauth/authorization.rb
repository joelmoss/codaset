# frozen_string_literal: true

class Oauth::Authorization
  attr_reader :redirect_uri, :scopes

  delegate :name, to: :@client, prefix: :client

  def initialize(request, user, fields)
    @user = user
    fields = fields.to_h.stringify_keys
    raise Oauth::InvalidRequest if !fields.values.all? { it.is_a?(String) && it.exclude?("\0") }
    raise Oauth::InvalidRequest if fields['response_type'] != 'code' || fields['client_id'].blank?

    @client = Oauth.client(fields['client_id'])
    @redirect_uri = fields['redirect_uri']
    raise Oauth::InvalidRequest if !@client || !registered_callback?

    @resource = Oauth.resource(request, @client.uid)
    raise Oauth::InvalidRequest if fields.fetch('resource', @resource) != @resource

    @challenge = fields['code_challenge']
    if fields['code_challenge_method'] != 'S256' || !@challenge&.match?(/\A[a-zA-Z0-9_-]{43}\z/)
      raise Oauth::InvalidRequest
    end

    @state = fields['state']
    @scopes = fields.fetch('scope', @client.scopes.to_s).split.uniq
    allowed = @client.scopes.to_a & Oauth::SCOPES
    raise Oauth::InvalidRequest if @scopes.exclude?('read') || (@scopes - allowed).any?
  end

  def approve(read_only: false)
    raise Oauth::InvalidRequest if !PrivateAccess.allows?(@user.email_address)

    permissions = read_only ? 'read' : scopes.join(' ')
    Oauth::Grant.transaction do
      grant = Oauth::Grant.create!(application: @client, email_address: @user.email_address,
                                   permissions:, resource: @resource)
      code = Doorkeeper::AccessGrant.create!(
        application: @client, resource_owner_id: grant.id, scopes: permissions, redirect_uri:,
        expires_in: 120, code_challenge: @challenge, code_challenge_method: 'S256'
      )
      callback(code: code.plaintext_token)
    end
  end

  def deny = callback(error: 'access_denied')

  private

    def registered_callback?
      return false if !Oauth.valid_callback?(redirect_uri)

      @client.redirect_uri.split.any? do |registered|
        next true if registered == redirect_uri

        # A native client binds a fresh loopback port for every sign-in (RFC 8252 §7.3).
        uri = URI.parse(registered)
        next false if !Oauth.loopback?(uri)

        requested = URI.parse(redirect_uri)
        requested.port = uri.port
        requested.to_s == uri.to_s
      end
    end

    def callback(**result)
      uri = URI.parse(redirect_uri)
      result[:state] = @state if @state
      uri.query = [uri.query.presence, URI.encode_www_form(result)].compact.join('&')
      uri.to_s
    end
end
