# frozen_string_literal: true

class PrivateAccess
  def self.current = Rails.application.config.x.access.policy

  def self.allows?(email) = !current || current.allows?(email)

  def initialize(env)
    @emails = env['PRIVATE_ACCESS_EMAILS'].to_s.split(',').map { it.strip.downcase }.compact_blank
    @enabled = env['PRIVATE_ACCESS'] == '1' && @emails.any?
  end

  def enabled? = @enabled

  def allows?(email) = enabled? && @emails.include?(email)
end
