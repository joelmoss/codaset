# frozen_string_literal: true

require 'test_helper'
require 'test_helpers/api_test_helper'

class ApiRateLimitsTest < ActionDispatch::IntegrationTest
  include ApiTestHelper

  class LimitedDiscoveryController < Api::V1::DiscoveryController
    rate_limit to: 0, within: 1.minute, store: ActiveSupport::Cache::MemoryStore.new
  end

  class LimitedCardsController < Api::V1::CardsController
    rate_limit to: 0, within: 1.minute, store: ActiveSupport::Cache::MemoryStore.new
  end

  test 'every operation documents the rate limit response' do
    ApiTestHelper.spec.fetch('paths').each_value do |item|
      item.except('parameters').each_value do |operation|
        ref = operation.dig('responses', '429', '$ref')
        assert_equal '#/components/responses/RateLimited', ref, operation.fetch('operationId')
      end
    end
  end

  test 'Rails rate limits return a retryable API error' do
    with_routing do |routes|
      routes.draw do
        get '/api/v1/context', to: LimitedDiscoveryController.action(:context)
        post '/api/v1/cards', to: LimitedCardsController.action(:create)
      end
      get('/api/v1/context', headers:)
      error = assert_api_response(:too_many_requests).fetch('error')
      assert_equal 'rate_limited', error['code']
      assert error['retryable']
      post('/api/v1/cards', headers:, as: :json)
      assert_equal error, assert_api_response(:too_many_requests).fetch('error')
    end
  end
end
