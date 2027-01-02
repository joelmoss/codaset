# frozen_string_literal: true

require 'test_helper'

class HealthControllerTest < ActionDispatch::IntegrationTest
  teardown { HealthController.revision = nil }

  test 'names the commit it is running, for the deploy job to compare' do
    HealthController.revision = 'abc123'
    get '/up'

    assert_response :success
    assert_equal 'abc123', response.headers['X-Revision']
  end

  test 'is healthy without a commit to name, as outside a release' do
    HealthController.revision = nil
    get '/up'

    assert_response :success
    assert_not response.headers.key?('X-Revision')
  end
end
