# frozen_string_literal: true

require 'bcrypt'

class OneTimePasscode < ApplicationRecord
  MAX_ATTEMPTS = 5
  EXPIRES_IN = 15.minutes
  CODE_ENCRYPTION_SALT = 'one-time-passcode-code'

  generates_token_for :magic_link, expires_in: EXPIRES_IN do
    used_at
  end

  attr_reader :code

  validates :email_address, :code_digest, :expires_at, presence: true

  normalizes :email_address, with: ->(email) { email.strip.downcase }

  def self.generate_for(email_address:, request:)
    code = SecureRandom.random_number(1_000_000).to_s.rjust(6, '0')

    create!(
      email_address: email_address,
      code_digest: BCrypt::Password.create(code),
      expires_at: EXPIRES_IN.from_now,
      ip_address: request.remote_ip.to_s,
      user_agent: request.user_agent.to_s.first(255)
    ).tap do |one_time_passcode|
      one_time_passcode.instance_variable_set(:@code, code)
    end
  end

  def self.encrypt_code(code)
    code_encryptor.encrypt_and_sign(
      code,
      expires_in: EXPIRES_IN,
      purpose: :one_time_passcode_delivery
    )
  end

  def self.decrypt_code(encrypted_code)
    code_encryptor.decrypt_and_verify(
      encrypted_code,
      purpose: :one_time_passcode_delivery
    )
  end

  def expired?
    expires_at.past?
  end

  def used?
    used_at.present?
  end

  def locked?
    attempts >= MAX_ATTEMPTS
  end

  def verifiable?
    !used? && !expired? && !locked?
  end

  def verify(submitted_code) # rubocop:disable Naming/PredicateMethod
    if BCrypt::Password.new(code_digest) == submitted_code.to_s
      true
    else
      update!(attempts: attempts + 1)
      false
    end
  end

  def consume!
    update!(used_at: Time.current)

    OneTimePasscode
      .where(email_address: email_address)
      .where.not(id: id)
      .delete_all
  end

  def self.code_encryptor
    secret = Rails.application.key_generator.generate_key(CODE_ENCRYPTION_SALT, 32)
    ActiveSupport::MessageEncryptor.new(secret, cipher: 'aes-256-gcm')
  end
  private_class_method :code_encryptor
end
