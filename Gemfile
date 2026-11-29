# frozen_string_literal: true

source 'https://rubygems.org', cooldown: 2

gem 'bcrypt', '~> 3.1.7'
gem 'bootsnap', require: false
gem 'pg', '~> 1.1'
gem 'rails', '~> 8.1.3'

# 8.0.3 fixes seven advisories published 2026-11-13 (GHSA-m5xw-3hrw-qcmf and others).
gem 'puma', '>= 8.0.3'

# Windows does not include zoneinfo files, so bundle the tzinfo-data gem
gem 'tzinfo-data', platforms: %i[windows jruby]

# Held to the range Action Cable's redis pubsub adapter declares — `gem "redis", ">= 4", "< 7"` as
# of Rails 8.1.4 (actioncable/lib/action_cable/subscription_adapter/redis.rb:5). Outside it the
# adapter refuses to load and cable.yml's production `adapter: redis` breaks; earlier Rails capped
# it at `< 6`, which is why this was once `~> 5.4`. Move past 6.x only after Action Cable's does.
# Sidekiq does not depend on this gem (it uses redis-client).
gem 'redis', '~> 6.1'
gem 'sidekiq'

gem 'dotenv'
# Solid Cache is the production cache, so rate limits are shared across containers.
gem 'solid_cache', '~> 1.0'

gem 'literal'
gem 'phlex'
gem 'phlexible'
# Phlex's `refract` (1.1.0, the latest) references Prism::MissingNode, which Prism 2 removed, so
# the Proscenium runtime server fails to boot on Prism 2. Lift this once refract supports it.
gem 'prism', '< 2'
gem 'proscenium-phlex'
gem 'proscenium-ui', github: 'joelmoss/proscenium-ui'
gem 'responders'
gem 'strip_attributes'

# The Workroom docs (/workroom/docs): Markdown from the workroom repo's docs-site/, highlighted on
# the server with classes, not inline styles, which the CSP refuses.
gem 'commonmarker', '~> 2.10'
gem 'rouge', '~> 5.1'

group :development, :test do
  gem 'brakeman', require: false
  gem 'bundler-audit', require: false
  gem 'debug', platforms: %i[mri windows], require: 'debug/prelude'

  # In test too: the Codaset cops (lib/rubocop/cop/codaset) are tested with rubocop-minitest's
  # assert_offense, under the Rails runner.
  gem 'rubocop-disable_syntax', require: false
  gem 'rubocop-minitest', require: false
  gem 'rubocop-performance', require: false
  gem 'rubocop-rails', require: false
  gem 'rubocop-rake', require: false
end

group :development do
  gem 'letter_thief', github: 'joelmoss/letter_thief'
  gem 'rails_caddy_dev'
  gem 'rubydex'
  gem 'web-console'

  gem 'mcp', '~> 1.11', require: false
end

group :test do
  gem 'capybara'
  # The driver for test/system. Chosen over selenium because two simultaneous browser sessions —
  # the whole point of testing a multiplayer feature — is a first-class thing here rather than a
  # fight. It pulls in playwright-ruby-client, which talks to the `playwright` npm CLI.
  #
  # playwright-ruby-client is pinned rather than floating, and the `playwright` npm devDependency is
  # pinned to match: the gem drives the CLI, and the CLI decides which Chromium build it wants.
  # 1.65 wants chromium-1255. **Bump both together**, and run
  # `./node_modules/.bin/playwright install chromium` after — a version skew between them fails at
  # driver launch, and a missing browser build fails on the first `visit`.
  gem 'capybara-playwright-driver', '~> 0.5.10'
  gem 'maxitest'
  gem 'minitest'
  gem 'minitest-focus'
  gem 'minitest-spec-rails'
  gem 'playwright-ruby-client', '~> 1.65.0'
  gem 'webmock', '~> 3.36'
  gem 'with_model'
end
