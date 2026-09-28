# frozen_string_literal: true

require 'octokit'

# Everything the Workroom broker asks GitHub, as the Workroom GitHub App or as one of its users.
#
# Every call maps GitHub's failures onto the broker's own error classes, because the grant rules
# depend on telling them apart (eng R14, CEO E8, eng R33, CEO X4):
#
#   status / body                                       error           grant outcome
#   401                                                 Unauthorized    reload, retry once, suspend
#   403 "SAML enforcement"                              SamlProtected   keep the last answer
#   403 "IP allow list"                                 IpAllowList     typed ip_allow_list error
#   403/429 rate limit                                  RateLimited     keep the last answer
#   404                                                 NotFound        caller decides
#   422 "not accessible to the parent installation"     NotCovered      App does not cover the repo
#   5xx, other 422, timeout, connection failure         Unavailable     keep the last answer
#   token endpoint `bad_refresh_token`                  RefreshRejected suspend until sign-in
#
# Repositories are addressed by ID wherever GitHub allows it, and any answer used for a decision
# must name the grant's repository ID (eng X1), or the call raises Unavailable.
module GithubApp
  API_TIMEOUT = { open_timeout: 5, timeout: 10 }.freeze
  NOT_COVERED = /not accessible to the parent installation/i
  TOKEN_PERMISSIONS = { contents: 'write', workflows: 'write' }.freeze

  class Error < StandardError
    attr_reader :status

    def initialize(message = nil, status: nil)
      @status = status
      super(message)
    end
  end

  class Unauthorized < Error; end
  class SamlProtected < Error; end
  class IpAllowList < Error; end
  class RateLimited < Error; end
  class NotFound < Error; end
  class NotCovered < Error; end
  class Unavailable < Error; end
  class RefreshRejected < Error; end

  # One minted installation token.
  Token = Data.define(:token, :expires_at)

  class << self
    # -- As the App ------------------------------------------------------------------------------

    # The installation covering `owner/name`, found with the App's own JWT, so it works for a
    # private repository the user's token cannot see (eng R24).
    def installation_id_for(full_name)
      translate { app_client.find_repository_installation(full_name)[:id] }
    end

    # Whether an installation still covers a repository ID (eng R29): asks for a metadata-read
    # token for exactly that repository and revokes it at once. :covered, :not_covered (the App is
    # installed but not on this repository), or :app_gone (the installation no longer exists).
    def coverage(installation_id, repository_id)
      token = mint(installation_id, repository_id, permissions: { metadata: 'read' })
      revoke_installation_token(token.token)
      :covered
    rescue NotCovered
      :not_covered
    rescue NotFound
      :app_gone
    end

    # A one-hour installation token for one repository, with contents and workflows write.
    def installation_token(installation_id, repository_id, permissions: TOKEN_PERMISSIONS)
      mint(installation_id, repository_id, permissions:)
    end

    # Revokes an installation token. GitHub only accepts this call authenticated as the token
    # itself; 401 means it is already revoked or expired, which is the outcome wanted.
    def revoke_installation_token(token)
      translate { client(access_token: token).delete('installation/token') }
      true
    rescue Unauthorized
      true
    end

    # Pending install requests for the App (R34): [{ account_login:, requester_id:, created_at: }].
    def installation_requests
      translate do
        app_client.get('app/installation-requests', per_page: 100).map do |request|
          { account_login: request.dig(:account, :login).to_s.downcase,
            requester_id: request.dig(:requester, :id), created_at: request[:created_at] }
        end
      end
    end

    # -- As a user -------------------------------------------------------------------------------

    # The repository by ID with the user's token: { id:, full_name:, push:, pull: }.
    def user_repository(user_token, repository_id)
      repository = translate do
        client(access_token: user_token).get("repositories/#{repository_id}")
      end
      if repository[:id] != repository_id
        raise Unavailable, "GitHub answered for repository #{repository[:id]}, " \
                           "not #{repository_id}"
      end

      summary(repository)
    end

    # The repository by `owner/name` with the user's token, used once at grant creation to learn
    # its ID.
    def user_repository_by_name(user_token, full_name)
      summary(translate { client(access_token: user_token).repository(full_name) })
    end

    # The signed-in user: { id:, login:, email: } where email is the verified primary address,
    # or nil when there is none.
    def user_profile(user_token)
      translate do
        api = client(access_token: user_token)
        user = api.user
        primary = api.emails.find { it[:primary] && it[:verified] }
        { id: user[:id], login: user[:login], email: primary&.dig(:email) }
      end
    end

    # -- OAuth (the App's user-authorization flow) -----------------------------------------------

    def authorize_url(state:, redirect_uri:)
      query = { client_id: config.fetch(:client_id), redirect_uri:, state: }.to_query
      "https://github.com/login/oauth/authorize?#{query}"
    end

    def install_url = "https://github.com/apps/#{config.fetch(:slug)}/installations/new"

    # Exchanges an authorization code for a user token pair.
    def exchange_code(code, redirect_uri:)
      token_request(code:, redirect_uri:)
    end

    # Refreshes a user token pair. GitHub answers `bad_refresh_token` for a used, expired or
    # revoked refresh token.
    def refresh(refresh_token)
      token_request(grant_type: 'refresh_token', refresh_token:)
    end

    # The user's current access token, refreshing it first when it is near expiry. Single-flight:
    # the identity row's lock (waiting at most 5 s) makes concurrent callers share one refresh,
    # since GitHub invalidates the old pair on every refresh (eng R6).
    def user_token_for(identity)
      identity.transaction do
        identity.class.connection.execute("SET LOCAL lock_timeout = '5s'")
        identity.lock!
        next identity.access_token if identity.access_token_fresh?
        raise RefreshRejected, 'no usable refresh token' if !identity.refresh_token_usable?

        identity.store_tokens!(refresh(identity.refresh_token))
        identity.access_token
      end
    rescue ActiveRecord::LockWaitTimeout
      raise Unavailable, 'timed out waiting for a token refresh'
    end

    # -- Plumbing --------------------------------------------------------------------------------

    def app_jwt(now = Time.current)
      key = OpenSSL::PKey::RSA.new(config.fetch(:private_key))
      payload = { iat: now.to_i - 60, exp: now.to_i + 540, iss: config.fetch(:client_id) }
      JWT.encode(payload, key, 'RS256')
    end

    private

      def config = Broker.github_app

      def app_client = client(bearer_token: app_jwt)

      def client(**) = Octokit::Client.new(**, connection_options: { request: API_TIMEOUT })

      def mint(installation_id, repository_id, permissions:)
        response = translate do
          app_client.create_app_installation_access_token(
            installation_id, repository_ids: [repository_id], permissions:
          )
        end
        repository_ids = Array(response[:repositories]).pluck(:id)
        if repository_ids != [repository_id]
          raise Unavailable, "token scoped to #{repository_ids.inspect}, not [#{repository_id}]"
        end

        Token.new(token: response[:token], expires_at: Time.zone.parse(response[:expires_at].to_s))
      end

      def summary(repository)
        permissions = repository[:permissions] || {}
        { id: repository[:id], full_name: repository[:full_name],
          push: permissions[:push] == true, pull: permissions[:pull] == true }
      end

      def token_request(**params)
        connection = Faraday.new(url: 'https://github.com', request: API_TIMEOUT)
        response = connection.post('/login/oauth/access_token') do |request|
          request.headers['Accept'] = 'application/json'
          request.body = params.merge(client_id: config.fetch(:client_id),
                                      client_secret: config.fetch(:client_secret)).to_query
        end
        body = JSON.parse(response.body.presence || '{}', symbolize_names: true)
        token_response(response.status, body)
      rescue Faraday::Error, JSON::ParserError => e
        raise Unavailable, "GitHub token endpoint failed: #{e.class}"
      end

      def token_response(status, body)
        case body[:error]
        when 'bad_refresh_token' then raise RefreshRejected, body[:error]
        when nil
          failed = status >= 500 || body[:access_token].blank?
          raise Unavailable.new('token endpoint', status:) if failed

          body
        else raise Unauthorized.new(body[:error], status:)
        end
      end

      # Runs a GitHub API call and translates its failure into this module's errors.
      def translate
        yield
      rescue Octokit::Unauthorized => e
        raise Unauthorized.new(e.message, status: 401)
      rescue Octokit::SAMLProtected => e
        raise SamlProtected.new(e.message, status: 403)
      rescue Octokit::TooManyRequests => e
        raise RateLimited.new(e.message, status: e.response_status)
      rescue Octokit::Forbidden => e
        raise IpAllowList.new(e.message, status: 403) if e.message.match?(/IP allow list/i)

        raise Unavailable.new(e.message, status: 403)
      rescue Octokit::NotFound => e
        raise NotFound.new(e.message, status: 404)
      rescue Octokit::UnprocessableEntity => e
        raise NotCovered.new(e.message, status: 422) if e.message.match?(NOT_COVERED)

        raise Unavailable.new(e.message, status: 422)
      rescue Octokit::ClientError => e
        raise RateLimited.new(e.message, status: 429) if e.response_status == 429

        raise Unavailable.new(e.message, status: e.response_status)
      rescue Octokit::ServerError, Faraday::Error => e
        raise Unavailable.new(e.message, status: e.try(:response_status))
      end
  end
end
