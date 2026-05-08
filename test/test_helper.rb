# frozen_string_literal: true

ENV['RAILS_ENV'] ||= 'test'

require_relative '../config/environment'
require 'rails/test_help'
require 'maxitest/autorun'
require 'fixture_kit/minitest'
require 'with_model'

BCrypt::Engine.cost = BCrypt::Engine::MIN_COST
WithModel.runner = :minitest

require_relative 'test_helpers/session_test_helper'

module ActiveSupport
  class TestCase
    extend WithModel

    parallelize(workers: :number_of_processors, threshold: 1)

    self.use_transactional_tests = true

    class << self
      alias with context
      alias without context
    end
  end
end
