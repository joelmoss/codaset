# frozen_string_literal: true

namespace :workflows do
  # Applies the definitions in Workflow::Template to Codaset's template workflows, each as a new
  # version its linked copies are offered, and does nothing to one that already matches. Every
  # deploy must run it after migrations (see CLAUDE.md), and the seeds do.
  desc "Bring Codaset's template workflows level with their definitions in Workflow::Template"
  task sync_templates: :environment do
    Workflow::Template.sync!.each { |key, outcome| puts "#{key}: #{outcome}" }
  end
end
