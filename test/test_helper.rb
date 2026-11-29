# frozen_string_literal: true

ENV['RAILS_ENV'] ||= 'test'

require_relative '../config/environment'
require 'rails/test_help'
require 'maxitest/autorun'
require 'with_model'

BCrypt::Engine.cost = BCrypt::Engine::MIN_COST
WithModel.runner = :minitest

require_relative 'test_helpers/session_test_helper'
require_relative 'test_helpers/card_position_test_helper'
require_relative 'test_helpers/workroom_docs_test_helper'

module ActiveSupport
  class TestCase
    extend WithModel
    include CardPositionTestHelper

    parallelize(workers: :number_of_processors, threshold: 1)

    # Drop this worker's `<db>_<n>` databases as the run ends. `db:drop` only knows the names
    # config/database.yml gives, so these would otherwise outlive every workroom that ran the
    # suite. Rails rebuilds them from the schema at the start of each parallel run anyway, so
    # dropping them here costs only a CREATE next time. Rails has already renamed this worker's
    # configs to `<db>_<n>`; VERBOSE=false keeps a "Dropped database" line per worker out of
    # the test output.
    #
    # The parent process runs these hooks too, as it shuts the workers down, but with no worker
    # number and its configs still naming the shared `<db>_test` — which must survive the run.
    parallelize_teardown do |worker|
      next if worker.nil?

      ActiveRecord::Base.connection_handler.clear_all_connections!(:all)
      verbose = ENV.fetch('VERBOSE', nil)
      begin
        ENV['VERBOSE'] = 'false'
        ActiveRecord::Base.configurations.configs_for(env_name: 'test', include_hidden: true)
                          .select(&:database_tasks?)
                          .each { ActiveRecord::Tasks::DatabaseTasks.drop(it) }
      ensure
        ENV['VERBOSE'] = verbose
      end
    end

    fixtures :all

    self.use_transactional_tests = true

    # Sync state is a process-level singleton and does not roll back with the test transaction,
    # so a head id written by one test would otherwise be visible to the next.
    teardown do
      Sync::Buffer.discard!
      Sync::Store.clear!
    end

    class << self
      alias with context
      alias without context
    end
  end
end
