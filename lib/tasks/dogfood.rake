# frozen_string_literal: true

namespace :dogfood do
  desc 'Fetch, verify and replace the entire disposable dogfood dataset'
  task reset: :environment do
    Dogfood::Reset.new.run
  rescue Dogfood::Reset::Failed => e
    abort e.message
  end

  desc 'Fetch and verify all dogfood sources without replacing the current dataset'
  task validate: :environment do
    Dogfood::Snapshot.new.validate!
  rescue Dogfood::Snapshot::Invalid => e
    abort e.message
  end
end
