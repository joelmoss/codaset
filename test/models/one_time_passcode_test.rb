# frozen_string_literal: true

require 'test_helper'
require 'concurrent'

class OneTimePasscodeTest < ActiveSupport::TestCase
  FakeRequest = Data.define(:remote_ip, :user_agent)

  test 'generate_for normalizes email and stores only a digest' do
    otp = OneTimePasscode.generate_for(
      email_address: ' PERSON@example.COM ',
      request: FakeRequest.new('192.0.2.1', 'test agent')
    )

    assert_equal 'person@example.com', otp.email_address
    assert_match(/\A\d{6}\z/, otp.code)
    assert_not_equal otp.code, otp.code_digest
    assert_equal BCrypt::Password.new(otp.code_digest), otp.code
    assert_equal '192.0.2.1', otp.ip_address
    assert_equal 'test agent', otp.user_agent
  end

  test 'encrypt_code round trips without exposing the plaintext code' do
    encrypted_code = OneTimePasscode.encrypt_code('123456')

    assert_not_includes encrypted_code, '123456'
    assert_equal '123456', OneTimePasscode.decrypt_code(encrypted_code)
  end

  test 'verify returns true for correct code without incrementing attempts' do
    otp = create_otp

    assert otp.verify('123456')
    assert_equal 0, otp.reload.attempts
  end

  test 'verify returns false for wrong code and increments attempts' do
    otp = create_otp

    assert_not otp.verify('000000')
    assert_equal 1, otp.reload.attempts
  end

  test 'locked expired and used passcodes are not verifiable' do
    assert_not create_otp(attempts: 5).verifiable?
    assert_not create_otp(expires_at: 1.minute.ago).verifiable?
    assert_not create_otp(used_at: Time.current).verifiable?
  end

  test 'consume marks current passcode used and deletes siblings' do
    otp = create_otp(email_address: 'person@example.com')
    sibling = create_otp(email_address: 'person@example.com')
    other = create_otp(email_address: 'other@example.com')

    otp.consume!

    assert_predicate otp.reload, :used?
    assert_not OneTimePasscode.exists?(sibling.id)
    assert OneTimePasscode.exists?(other.id)
  end

  test 'expired passcode is not verifiable after expiry window' do
    otp = create_otp

    travel 16.minutes do
      assert_predicate otp, :expired?
      assert_not otp.verifiable?
    end
  end

  test 'concurrent verification only consumes once' do
    otp = create_otp
    latch = Concurrent::CountDownLatch.new(2)
    results = Queue.new

    threads = Array.new(2) do
      Thread.new do
        ActiveRecord::Base.connection_pool.with_connection do
          passcode = OneTimePasscode.find(otp.id)
          latch.count_down
          latch.wait

          passcode.with_lock do
            if passcode.verifiable? && passcode.verify('123456')
              passcode.consume!
              results << true
            else
              results << false
            end
          end
        end
      end
    end

    threads.each(&:join)

    successes = 2.times.count { results.pop }
    assert_equal 1, successes
    assert_predicate otp.reload, :used?
  end

  private

    def create_otp(code: '123456', email_address: 'person@example.com', **attributes)
      OneTimePasscode.create!(
        {
          email_address: email_address,
          code_digest: BCrypt::Password.create(code),
          expires_at: 15.minutes.from_now
        }.merge(attributes)
      )
    end
end
