# frozen_string_literal: true

require 'test_helper'

class BrokerTest < ActiveSupport::TestCase
  test 'no secrets are missing in the test environment' do
    assert_empty Broker.missing_secrets
  end

  test 'names each missing GitHub App secret' do
    with_github_app(Broker.github_app.merge(private_key: nil, slug: '')) do
      assert_equal %w[github_app.private_key github_app.slug], Broker.missing_secrets
    end
  end

  test 'names a missing encryption key' do
    original = ActiveRecord::Encryption.config.primary_key
    ActiveRecord::Encryption.config.primary_key = nil

    assert_includes Broker.missing_secrets, 'active_record_encryption.primary_key'
  ensure
    ActiveRecord::Encryption.config.primary_key = original
  end

  test 'require_secrets! raises with the missing names' do
    with_github_app(Broker.github_app.merge(client_secret: nil)) do
      error = assert_raises(Broker::MissingSecret) { Broker.require_secrets! }

      assert_equal ['github_app.client_secret'], error.names
    end
  end

  private

    def with_github_app(config)
      original = Rails.configuration.x.github_app
      Rails.configuration.x.github_app = config
      yield
    ensure
      Rails.configuration.x.github_app = original
    end
end
