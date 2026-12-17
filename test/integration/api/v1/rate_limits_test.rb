# frozen_string_literal: true

require 'test_helper'
require 'test_helpers/api_test_helper'

class ApiRateLimitsTest < ActionDispatch::IntegrationTest
  include ApiTestHelper

  class LimitedDiscoveryController < Api::V1::DiscoveryController
    rate_limit to: 0, within: 1.minute, store: ActiveSupport::Cache::MemoryStore.new
  end

  test 'every read documents the rate limit response' do
    ApiTestHelper.spec.fetch('paths').each do |path, item|
      next if !item.key?('get')

      ref = item.dig('get', 'responses', '429', '$ref')
      assert_equal '#/components/responses/RateLimited', ref, path
    end
  end

  test 'Rails rate limits return a retryable API error' do
    with_routing do |routes|
      routes.draw { get '/api/v1/context', to: LimitedDiscoveryController.action(:context) }
      get('/api/v1/context', headers:)
      error = assert_api_response(:too_many_requests).fetch('error')
      assert_equal 'rate_limited', error['code']
      assert error['retryable']
    end
  end
end
