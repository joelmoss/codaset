# frozen_string_literal: true

ENV['RAILS_ENV'] ||= 'test'

require_relative '../config/environment'
require 'rails/test_help'
require 'maxitest/autorun'
require 'with_model'

BCrypt::Engine.cost = BCrypt::Engine::MIN_COST
WithModel.runner = :minitest

require_relative 'test_helpers/session_test_helper'
require_relative 'test_helpers/workflows_test_helper'
require_relative 'test_helpers/lock_test_helper'

module ActiveSupport
  class TestCase
    extend WithModel
    include WorkflowsTestHelper
    include LockTestHelper

    # Under Rails' threshold of 50 tests, starting the workers takes longer than the tests do.
    parallelize(workers: :number_of_processors)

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
