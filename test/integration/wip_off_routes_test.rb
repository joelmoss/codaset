# frozen_string_literal: true

require 'test_helper'
require 'open3'

# Development and test keep the WIP gate. Check it in a subprocess because the suite sets WIP.
class WipOffRoutesTest < ActiveSupport::TestCase
  EXPECTED = ['GET /', 'GET /up'].sort.freeze

  SCRIPT = <<~RUBY
    Rails.application.routes.routes.each do |route|
      path = route.path.spec.to_s.delete_suffix('(.:format)')
      next if path.start_with?('/rails/', '/cable')

      puts "\#{route.verb} \#{path}"
    end
  RUBY

  test 'the WIP-off route set is exactly the public pages and the health check' do
    env = { 'WIP' => nil, 'RAILS_ENV' => 'test' } # nil unsets it in the child
    output, status = Open3.capture2(env, 'bin/rails', 'runner', SCRIPT, chdir: Rails.root.to_s)

    assert_predicate status, :success?
    assert_equal EXPECTED, output.lines.map(&:strip).grep(%r{\A[A-Z]+ /}).uniq.sort
  end
end
