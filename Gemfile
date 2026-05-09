# frozen_string_literal: true

source 'https://rubygems.org'

gem 'bcrypt', '~> 3.1.7'
gem 'bootsnap', require: false
gem 'pg', '~> 1.1'
gem 'puma'
gem 'rails', '~> 8.1.3'

# Windows does not include zoneinfo files, so bundle the tzinfo-data gem
gem 'tzinfo-data', platforms: %i[windows jruby]

# Use the database-backed adapters for Rails.cache, Active Job, and Action Cable
gem 'solid_cable'
gem 'solid_cache'
gem 'solid_queue'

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
  gem 'rubocop-rails-omakase', require: false
end

group :development do
  # keep letter_thief pinned as per https://github.com/coorasse/letter_thief/issues/73
  # until https://github.com/coorasse/letter_thief/pull/72 is merged and released
  gem 'letter_thief', '~> 0.3.0'

  gem 'rails_caddy_dev'
  gem 'web-console'

  gem 'rubocop-disable_syntax', require: false
  gem 'rubocop-minitest', require: false
  gem 'rubocop-performance', require: false
  gem 'rubocop-rails', require: false
  gem 'rubocop-rake', require: false
end

group :test do
  gem 'capybara'
  gem 'fixture_kit'
  gem 'maxitest'
  gem 'minitest'
  gem 'minitest-focus'
  gem 'minitest-spec-rails'
  gem 'with_model'
end
