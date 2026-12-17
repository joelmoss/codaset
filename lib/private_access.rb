# frozen_string_literal: true

class PrivateAccess
  def self.current = Rails.application.config.x.access.policy

  def self.allows?(email) = !current || current.allows?(email)

  def initialize(env)
    @emails = env['PRIVATE_ACCESS_EMAILS'].to_s.split(',').map { it.strip.downcase }.compact_blank
    # Imported contributors can hold assignments but their reserved addresses cannot sign in.
    @emails.reject! { it.end_with?('.invalid') }
    @enabled = env['PRIVATE_ACCESS'] == '1' && @emails.any?
  end

  def enabled? = @enabled

  def allows?(email) = enabled? && !revoked?(email)

  # Removal is independent of the switch and dataset. The API can retire a configured
  # credential even when its operator has no account in the current dataset.
  def revoked?(email) = @emails.exclude?(email)

  # Commits every revocation before publishing any disconnect. Session.resume checks the
  # allowlist on each request, so a disconnect that cannot be published is reported, not fatal.
  def apply!
    retained = []
    Session.transaction do
      OneTimePasscode.where.not(email_address: @emails).delete_all
      Session.preload(:user).find_each do |session|
        if revoked?(session.user.email_address)
          session.destroy!
        elsif !enabled?
          retained << session
        end
      end
    end
    retained.each(&:disconnect_clients)
  end
end
