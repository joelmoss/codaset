# frozen_string_literal: true

namespace :dogfood do
  desc 'Check the committed dataset and its operator without opening private access'
  task status: :environment do
    Dogfood::Maintenance.with_access do |admitted|
      abort 'Replacement in progress. Check again after it finishes.' if !admitted

      dataset = Dataset.current
      abort 'No committed dataset.' if !dataset

      puts "Current dataset #{dataset.id} imported #{dataset.imported_at.iso8601}"
      operator = User.find_by(email_address: ENV['DOGFOOD_OPERATOR_EMAIL'].to_s)
      names = Seeds::Exporters.snapshot_sources.values.pluck('organisation').uniq.sort
      teams = Organisation.where(codaset: false, personal: false, name: names, creator: operator)
      # Exactly one administered organisation per name: a renamed duplicate can't stand in for a
      # missing one.
      owned = teams.select { it.admin?(operator) }.map(&:name).sort
      puts "Operator administers #{(names & owned).size} of #{names.size} imported organisations"
      abort 'Check DOGFOOD_OPERATOR_EMAIL and ownership.' if owned != names
    end
  end

  desc 'List what has changed in Codaset since the import, which replacing it would lose'
  task changes: :environment do
    dataset = Dataset.current
    abort 'No committed dataset.' if !dataset

    Dogfood::LocalChanges.new(dataset).report($stdout)
  end

  desc 'Replace the entire dataset in development or test, or production\'s once'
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
