# frozen_string_literal: true

require 'test_helper'

# Every request asks for Sidekiq's stylesheet: auth wraps the whole mount, assets included, and a
# static file needs no Redis, which CI does not run.
class SidekiqWebTest < ActionDispatch::IntegrationTest
  LOGIN = { username: 'ops', password: 'correct horse' }.freeze
  PATH = '/sidekiq/stylesheets/style.css'

  test 'refuses a request with no login' do
    with_login(LOGIN) { get PATH }

    assert_response :unauthorized
  end

  test 'refuses a wrong password' do
    with_login(LOGIN) { get PATH, headers: auth('ops', 'wrong') }

    assert_response :unauthorized
  end

  test 'refuses everyone when no password is configured' do
    with_login(nil) { get PATH, headers: auth('', '') }

    assert_response :unauthorized
  end

  test 'serves the configured login' do
    with_login(LOGIN) { get PATH, headers: auth('ops', 'correct horse') }

    assert_response :success
  end

  private

    # Swaps the whole credentials object, because EncryptedConfiguration answers unknown methods as
    # key lookups. Hand-rolled: minitest 6 split `stub` out of the bundle.
    def with_login(login)
      app = Rails.application
      original = app.method(:credentials)
      app.define_singleton_method(:credentials) { ActiveSupport::OrderedOptions[sidekiq_web: login] }
      yield
    ensure
      app.define_singleton_method(:credentials, original)
    end

    def auth(username, password)
      encoded = ActionController::HttpAuthentication::Basic.encode_credentials(username, password)
      { 'Authorization' => encoded }
    end
end
