# frozen_string_literal: true

require 'test_helper'
require 'open3'

# With WIP unset (production today), only these routes answer: the public pages, the health
# check, and the Workroom broker. Everything else stays behind the WIP gate. Checked in a
# subprocess, because the suite itself runs with WIP set (eng R18).
class WipOffRoutesTest < ActiveSupport::TestCase
  EXPECTED = [
    'GET /', 'GET /up', 'GET /workroom', 'GET /install/:owner',
    'GET /workroom/account', 'DELETE /workroom/account/devices/:id', 'POST /workroom/account/check',
    'DELETE /workroom/session',
    'GET /workroom/sign-in', 'GET /workroom/sign-in/callback', 'GET /workroom/sign-in/link',
    'POST /workroom/sign-in/link', 'POST /workroom/sign-in/link/resend',
    'GET /workroom/sign-in/result', 'GET /workroom/sign-in/:id',
    'POST /broker/devices', 'POST /broker/sign-in-attempts/:id/complete', 'POST /broker/grants',
    'DELETE /broker/grants/:id', 'GET /broker/install-status', 'POST /broker/base-clone-tokens',
    'POST /broker/enrolments', 'POST /broker/tokens'
  ].sort.freeze

  SCRIPT = <<~RUBY
    Rails.application.routes.routes.each do |route|
      path = route.path.spec.to_s.delete_suffix('(.:format)')
      next if path.start_with?('/rails/', '/cable')

      puts "\#{route.verb} \#{path}"
    end
  RUBY

  test 'the WIP-off route set is exactly the public pages, the health check and the broker' do
    env = { 'WIP' => nil, 'RAILS_ENV' => 'test' } # nil unsets it in the child
    output, status = Open3.capture2(env, 'bin/rails', 'runner', SCRIPT, chdir: Rails.root.to_s)

    assert_predicate status, :success?
    assert_equal EXPECTED, output.lines.map(&:strip).grep(%r{\A[A-Z]+ /}).uniq.sort
  end
end
