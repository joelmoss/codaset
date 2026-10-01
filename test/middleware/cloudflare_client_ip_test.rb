# frozen_string_literal: true

require 'test_helper'

class CloudflareClientIpTest < ActiveSupport::TestCase
  EDGE = '162.158.1.2'
  VISITOR = '203.0.113.7'

  # The remote_ip Rails would see, behind the same middleware order as the app.
  def remote_ip(env)
    seen = nil
    app = lambda do |e|
      seen = ActionDispatch::Request.new(e).remote_ip
      [200, {}, []]
    end
    stack = CloudflareClientIp.new(ActionDispatch::RemoteIp.new(app))
    stack.call(Rack::MockRequest.env_for('/', { 'REMOTE_ADDR' => '127.0.0.1' }.merge(env)))
    seen
  end

  test 'through Cloudflare and Caddy, the visitor is the CF-Connecting-IP' do
    assert_equal VISITOR, remote_ip('HTTP_X_FORWARDED_FOR' => EDGE,
                                    'HTTP_CF_CONNECTING_IP' => VISITOR)
  end

  test 'works when Caddy trusts Cloudflare and appends, and for IPv6' do
    assert_equal VISITOR, remote_ip('HTTP_X_FORWARDED_FOR' => "6.6.6.6, #{VISITOR}, #{EDGE}",
                                    'HTTP_CF_CONNECTING_IP' => VISITOR)
    assert_equal '2001:db8::1', remote_ip('HTTP_X_FORWARDED_FOR' => '2606:4700::1',
                                          'HTTP_CF_CONNECTING_IP' => '2001:db8::1')
  end

  test 'a forged header sent straight to the server is ignored' do
    assert_equal '198.51.100.9', remote_ip('HTTP_X_FORWARDED_FOR' => '198.51.100.9',
                                           'HTTP_CF_CONNECTING_IP' => VISITOR)
  end

  test 'a peer that is not a trusted proxy is not trusted to name Cloudflare' do
    assert_not_equal VISITOR, remote_ip('REMOTE_ADDR' => '198.51.100.9',
                                        'HTTP_X_FORWARDED_FOR' => EDGE,
                                        'HTTP_CF_CONNECTING_IP' => VISITOR)
  end

  test 'a malformed or network CF-Connecting-IP changes nothing' do
    %w[not-an-ip 203.0.113.0/24].each do |value|
      assert_equal EDGE, remote_ip('HTTP_X_FORWARDED_FOR' => EDGE, 'HTTP_CF_CONNECTING_IP' => value)
    end
  end

  test 'the app runs it before ActionDispatch::RemoteIp' do
    middleware = Rails.application.middleware.map(&:klass)

    assert_operator middleware.index(CloudflareClientIp), :<,
                    middleware.index(ActionDispatch::RemoteIp)
  end
end
