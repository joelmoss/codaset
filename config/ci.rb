# frozen_string_literal: true

# Run using bin/ci

CI.run do
  step 'Setup', 'bin/setup --skip-server'

  step 'Style: Ruby', 'bin/rubocop'

  step 'Security: Gem audit', 'bin/bundler-audit'
  step 'Security: Brakeman code analysis',
       'bin/brakeman --quiet --no-pager --exit-on-warn --exit-on-error'
  step 'Tests: Rails', 'bin/rails test'
  step 'Tests: JS (bun)', 'bun test'
  step 'Tests: Seeds', 'env RAILS_ENV=test bin/rails db:seed:replant'

  # System tests are deliberately NOT in the default path. They drive two real browsers against a
  # real WebSocket, which is exactly what makes them worth having and exactly what makes them the
  # slowest and least stable thing here — and CI has no Chromium in the shared ms-playwright cache
  # this machine relies on. Run them locally with `bin/dev test:system`; turn this on once they have
  # proven stable and CI has a browser.
  # step "Tests: System", "bin/dev test:system"

  # Optional: set a green GitHub commit status to unblock PR merge.
  # Requires the `gh` CLI and `gh extension install basecamp/gh-signoff`.
  # if success?
  #   step "Signoff: All systems go. Ready for merge and deploy.", "gh signoff"
  # else
  #   failure "Signoff: CI failed. Do not merge or deploy.", "Fix the issues and try again."
  # end
end
