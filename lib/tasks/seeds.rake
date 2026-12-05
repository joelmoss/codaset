# frozen_string_literal: true

namespace :seeds do
  # Fetches the real seed set from its sources (db/seeds/sources.yml) into db/seeds/real, which
  # `db:seed` then loads. Reads the network, so it is never part of seeding itself.
  desc 'Export real tickets for the seeds: every source, or seeds:export[<source>] for one'
  task :export, [:source] => :environment do |_, args|
    Seeds::Exporters.export!(args[:source]).each do |path|
      puts "Wrote #{path.relative_path_from(Rails.root)}"
    end
  end
end
