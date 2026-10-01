# frozen_string_literal: true

require 'ipaddr'

# Production runs Cloudflare -> Caddy (Hatchbox) -> Puma. Caddy does not trust Cloudflare's
# X-Forwarded-For unless it is told to, so it replaces it with the address of the Cloudflare edge it
# heard from (Caddy 2.5+, `addForwardedHeaders`). `request.remote_ip` then names that edge, and
# every limit keyed on it (`rate_limit`, `Broker.rate_limit_store`) is shared by everyone behind
# the same edge.
#
# Cloudflare sends the visitor's address in CF-Connecting-IP, which Caddy passes through as it
# came. This trusts that header only when the request provably came through Cloudflare: Rails'
# peer is a trusted proxy (Caddy, on this server), and the hop Caddy last wrote into
# X-Forwarded-For, the address it heard from, is one of Cloudflare's. A request sent straight to
# the server arrives with the sender's own address there, so a forged CF-Connecting-IP is ignored.
class CloudflareClientIp
  # https://www.cloudflare.com/ips-v4 and https://www.cloudflare.com/ips-v6, fetched 2026-10-01.
  # ponytail: hardcoded; refresh from those two lists when Cloudflare announces a change.
  RANGES = %w[
    173.245.48.0/20 103.21.244.0/22 103.22.200.0/22 103.31.4.0/22 141.101.64.0/18
    108.162.192.0/18 190.93.240.0/20 188.114.96.0/20 197.234.240.0/22 198.41.128.0/17
    162.158.0.0/15 104.16.0.0/13 104.24.0.0/14 172.64.0.0/13 131.0.72.0/22
    2400:cb00::/32 2606:4700::/32 2803:f800::/32 2405:b500::/32 2405:8100::/32
    2a06:98c0::/29 2c0f:f248::/32
  ].map { IPAddr.new(it) }.freeze

  def initialize(app)
    @app = app
  end

  def call(env)
    client = address(env['HTTP_CF_CONNECTING_IP'])
    env['HTTP_X_FORWARDED_FOR'] = client.to_s if client && via_cloudflare?(env)
    @app.call(env)
  end

  private

    def via_cloudflare?(env)
      peer = address(env['REMOTE_ADDR'])
      edge = address(env['HTTP_X_FORWARDED_FOR'].to_s.split(',').last)
      peer && edge && ActionDispatch::RemoteIp::TRUSTED_PROXIES.any? { it.include?(peer) } &&
        RANGES.any? { it.include?(edge) }
    end

    # One address; IPAddr would also take a network ("1.2.3.0/24").
    def address(value)
      IPAddr.new(value.strip) if value.present? && value.exclude?('/')
    rescue IPAddr::Error
      nil
    end
end

Rails.application.config.middleware.insert_before ActionDispatch::RemoteIp, CloudflareClientIp
