# frozen_string_literal: true

require 'test_helper'

class PrivateAccessCredentialTest < ActiveSupport::TestCase
  setup do
    @operator = users(:one).email_address
    @token = SecureRandom.hex(32)
  end

  test 'a blank or unlisted operator stores no credential, so fixing the address enables it' do
    ['', 'typo@example.test'].each do |operator|
      assert_includes capture_log { policy(operator:).apply! }, 'DOGFOOD_OPERATOR_EMAIL'
    end
    assert_empty ApiCredential.all

    access = policy
    access.apply!
    assert_equal users(:one), access.authenticate("Bearer #{@token}")
  end

  test 'a blank operator still retires the credential that was active' do
    policy.apply!
    capture_log { policy(operator: '').apply! }
    access = policy
    access.apply!
    assert_nil access.authenticate("Bearer #{@token}")
  end

  test 'surrounding whitespace in the configured token is ignored' do
    access = policy(token: " #{@token}\n")
    access.apply!
    assert_equal users(:one), access.authenticate("Bearer #{@token}")
  end

  # RFC 7235: the authentication scheme is case-insensitive.
  test 'the bearer scheme matches in any case' do
    access = policy
    access.apply!
    %w[bearer BEARER].each do |scheme|
      assert_equal users(:one), access.authenticate("#{scheme} #{@token}")
    end
  end

  test 'a short token or one with characters a bearer token cannot carry is refused' do
    ['a' * 31, "#{'a' * 32}!", "#{'a' * 16} #{'a' * 16}"].each do |token|
      access = policy(token:)
      assert_includes capture_log { access.apply! }, 'DOGFOOD_API_TOKEN'
      assert_nil access.authenticate("Bearer #{token}")
    end
    assert_empty ApiCredential.all
  end

  private

    def policy(operator: @operator, token: @token)
      PrivateAccess.new('PRIVATE_ACCESS' => '1', 'PRIVATE_ACCESS_EMAILS' => @operator,
                        'DOGFOOD_OPERATOR_EMAIL' => operator, 'DOGFOOD_API_TOKEN' => token)
    end

    def capture_log
      io = StringIO.new
      logger = Rails.logger
      Rails.logger = ActiveSupport::Logger.new(io)
      yield
      io.string
    ensure
      Rails.logger = logger
    end
end
