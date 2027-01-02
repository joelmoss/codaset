# frozen_string_literal: true

# Rails' own health check, which also names the commit it is running. The deploy job in
# .github/workflows/ci.yml waits for the one it asked for.
class HealthController < Rails::HealthController
  # Hatchbox writes this file into each release. Read as the app boots, and never again: an old
  # process that outlives the release it came from must not claim to be the new one.
  class_attribute :revision, default: Rails.root.glob('REVISION').first&.read&.strip

  before_action { response.set_header('X-Revision', revision) if revision }
end
