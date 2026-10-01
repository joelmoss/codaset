# frozen_string_literal: true

source 'https://rubygems.org', cooldown: 5

gem 'bcrypt', '~> 3.1.7'
gem 'bootsnap', require: false
gem 'pg', '~> 1.1'
gem 'puma'
gem 'rails', '~> 8.1.3'

# Windows does not include zoneinfo files, so bundle the tzinfo-data gem
gem 'tzinfo-data', platforms: %i[windows jruby]

# Pinned below 6 because Action Cable's redis pubsub adapter declares
# `gem "redis", ">= 4", "< 6"` (actioncable/lib/action_cable/subscription_adapter/redis.rb:5).
# Unconstrained, Bundler resolved redis 6.0.0 and the adapter refused to load — which means
# cable.yml's `adapter: redis` was already broken in production, latent only because nothing
# used Action Cable yet. Sidekiq does not depend on this gem (it uses redis-client), so 5.x
# costs nothing here.
gem 'redis', '~> 5.4'
gem 'sidekiq'

# Pinned below 3 because Rails 8.1.3.1's signed cookie jar calls the JSON serializer with two
# arguments, and json 3.0 dropped that arity: `cookies.signed[:session_id]` raises
# `ArgumentError: wrong number of arguments (given 2, expected 1)`. Measured, not guessed — a
# transitive bump to 3.0.2 turned 153 tests red, every one of them an authenticated request.
#
# json is not a direct dependency; it arrived as incidental churn from an unrelated `bundle
# update`, which is exactly why the constraint lives here rather than in a lockfile nobody reads.
# Lift it when Rails ships support.
gem 'json', '< 3'

gem 'dotenv'
# The Workroom credential broker (joelmoss/workroom#250): octokit talks to GitHub as the App and as
# each user, jwt signs the App's RS256 assertions and verifies the Macs' and agents' ES256 proofs,
# and Solid Cache is the production cache that holds proof replay ids and rate limits across
# containers.
gem 'jwt', '~> 3.3'
gem 'octokit', '~> 10.0'
gem 'solid_cache', '~> 1.0'

gem 'literal'
gem 'phlex'
gem 'phlexible'
gem 'proscenium-phlex'
gem 'proscenium-ui', github: 'joelmoss/proscenium-ui'
gem 'responders'
gem 'strip_attributes'

group :development, :test do
  gem 'brakeman', require: false
  gem 'bundler-audit', require: false
  gem 'debug', platforms: %i[mri windows], require: 'debug/prelude'
end

group :development do
  gem 'letter_thief', github: 'joelmoss/letter_thief'
  gem 'rails_caddy_dev'
  gem 'rubydex'
  gem 'web-console'

  gem 'mcp', '~> 1.6', require: false
  gem 'rubocop-disable_syntax', require: false
  gem 'rubocop-minitest', require: false
  gem 'rubocop-performance', require: false
  gem 'rubocop-rails', require: false
  gem 'rubocop-rake', require: false
end

group :test do
  gem 'capybara'
  # The driver for test/system. Chosen over selenium because two simultaneous browser sessions —
  # the whole point of testing a multiplayer feature — is a first-class thing here rather than a
  # fight. It pulls in playwright-ruby-client, which talks to the `playwright` npm CLI.
  #
  # playwright-ruby-client is pinned rather than floating, and the `playwright` npm devDependency is
  # pinned to match: the gem drives the CLI, and the CLI decides which Chromium build it wants.
  # 1.63 wants chromium-1243. **Bump both together**, and run
  # `./node_modules/.bin/playwright install chromium` after — a version skew between them fails at
  # driver launch, and a missing browser build fails on the first `visit`.
  gem 'capybara-playwright-driver', '~> 0.5.10'
  gem 'maxitest'
  gem 'minitest'
  gem 'minitest-focus'
  gem 'minitest-spec-rails'
  gem 'playwright-ruby-client', '~> 1.63.0'
  gem 'webmock', '~> 3.26'
  gem 'with_model'
end
