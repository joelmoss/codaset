# frozen_string_literal: true

require 'test_helper'
require 'open3'

# With WIP unset (production today), only these routes answer: the public pages, the Workroom docs
# and the health check. Everything else stays behind the WIP gate. Checked in a subprocess,
# because the suite itself runs with WIP set (eng R18).
class WipOffRoutesTest < ActiveSupport::TestCase
  EXPECTED = [
    'GET /', 'GET /up', 'GET /workroom', 'GET /workroom/download',
    # The Workroom docs (WorkroomDocsController).
    'GET /workroom/docs', 'GET /workroom/docs/*page', 'GET /workroom/docs/images/*path',
    'GET /workroom/docs/llms.txt', 'GET /workroom/docs/search.json'
  ].sort.freeze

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
