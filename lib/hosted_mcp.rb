# frozen_string_literal: true

require 'mcp'
require 'mcp/server/transports/streamable_http_transport'

module HostedMcp
  # Each HTTP request gets its own principal and tool list. No server state or sticky
  # sessions are needed across workers. One dataset lease spans all calls inside a tool.
  def self.call(env)
    request = ActionDispatch::Request.new(env)
    issuer = Oauth.issuer(request)
    origin = request.get_header('HTTP_ORIGIN')
    return [403, {}, []] if origin && origin != issuer

    Dogfood::Maintenance.with_access do |admitted|
      return [503, { 'retry-after' => '5' }, []] if !admitted

      access = Oauth::Grant.authenticate(request, '/mcp')
      if !access
        challenge = %(Bearer resource_metadata="#{issuer}/.well-known/oauth-protected-resource/mcp")
        return [401, { 'www-authenticate' => challenge, 'cache-control' => 'no-store' }, []]
      end

      api = Api.new(issuer, access)
      server = Tools.build(scopes: access.scopes, api:, host: issuer)
      transport = MCP::Server::Transports::StreamableHTTPTransport.new(
        server, stateless: true, enable_json_response: true, allowed_hosts: [URI(issuer).host],
                serve_subscriptions_listen: false
      )
      status, headers, body = transport.call(env)
      [status, headers.merge('cache-control' => 'no-store'), body]
    end
  end

  # Dispatch through the existing JSON routes without a network hop or forwarding a bearer
  # token. Only this in-process request can set the non-HTTP Rack environment entry.
  class Api
    def initialize(issuer, access)
      @base = "#{issuer}/api/v1"
      @access = access
    end

    def call(method, path, query: {}, body: nil, headers: {})
      url = @base + path
      url += "?#{query.to_query}" if query.present?
      env = Rack::MockRequest.env_for(url, method: method.to_s.upcase, input: body&.to_json)
      env['CONTENT_TYPE'] = 'application/json' if body
      env['HTTP_IDEMPOTENCY_KEY'] = headers['Idempotency-Key']
      env['codaset.mcp.access'] = @access
      status, _, response = Rails.application.routes.call(env)
      result = +''
      response.each { |part| result << part }
      [status, result.empty? ? {} : JSON.parse(result)]
    ensure
      response.close if response.respond_to?(:close)
    end
  end
end
