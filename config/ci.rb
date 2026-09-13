# frozen_string_literal: true

# Run using bin/ci

CI.run do
  step 'Setup', 'bin/setup --skip-server'

  step 'Style: Ruby', 'bin/rubocop'

  step 'Security: Gem audit', 'bin/bundler-audit'
  step 'Security: Brakeman code analysis',
       'bin/brakeman --quiet --no-pager --exit-on-warn --exit-on-error'
  # WIP=1 because the entire authenticated app is behind `if ENV.key?('WIP')` in routes.rb. The gate
  # exists to keep unfinished routes out of a deployed app, not out of the test suite — without it
  # every route helper is undefined and the run dies with ~100 NoMethodErrors that look like a
  # broken app rather than a missing flag. `bin/dev test` supplies it from .env.local; CI has no
  # such file, so it is set here.
  step 'Tests: Rails', 'env WIP=1 bin/rails test'
  step 'Tests: JS (bun)', 'bun test'
  step 'Tests: Seeds', 'env RAILS_ENV=test bin/rails db:seed:replant'

  # System tests are deliberately NOT in the default path. They drive two real browsers against a
  # real WebSocket, which is exactly what makes them worth having and exactly what makes them the
  # slowest and least stable thing here — and CI has no Chromium. Run them locally with
  # `bin/dev test:system`; turn this on once they have proven stable and CI runs
  # `./node_modules/.bin/playwright install chromium` as a setup step.
  # step "Tests: System", "bin/dev test:system"

  # Optional: set a green GitHub commit status to unblock PR merge.
  # Requires the `gh` CLI and `gh extension install basecamp/gh-signoff`.
  # if success?
  #   step "Signoff: All systems go. Ready for merge and deploy.", "gh signoff"
  # else
  #   failure "Signoff: CI failed. Do not merge or deploy.", "Fix the issues and try again."
  # end
end
