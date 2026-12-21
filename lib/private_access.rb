# frozen_string_literal: true

class PrivateAccess
  API_SCOPES = %w[read cards:write comments:write].freeze
  # RFC 6750 token68, the only form `authenticate` accepts in a header.
  TOKEN = %r{[a-z0-9._~+/-]+=*}i
  # The README asks for 32 random bytes. Anything shorter than 32 characters is refused.
  MIN_TOKEN_LENGTH = 32
  attr_reader :api_scopes

  def self.current = Rails.application.config.x.access.policy

  def self.allows?(email) = !current || current.allows?(email)

  def initialize(env)
    @api_scopes = API_SCOPES & env.fetch('DOGFOOD_API_SCOPES',
                                         API_SCOPES.join(',')).split(',').map(&:strip)
    @operator = env['DOGFOOD_OPERATOR_EMAIL'].to_s.strip.downcase
    configure_token(env['DOGFOOD_API_TOKEN'].to_s.strip)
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

  def authenticate(header)
    return if !(allows?(@operator) && @token_digest)

    token = header.to_s[/\ABearer +(#{TOKEN})\z/io, 1]
    return if !(token && ActiveSupport::SecurityUtils.secure_compare(
      Digest::SHA256.hexdigest(token), @token_digest
    ))

    return if !ApiCredential.exists?(token_digest: @token_digest, revoked_at: nil,
                                     operator_digest: Digest::SHA256.hexdigest(@operator))

    User.find_by(email_address: @operator)
  end

  # Commits every revocation before publishing any disconnect. Session.resume checks the
  # allowlist on each request, so a disconnect that cannot be published is reported, not fatal.
  def apply!
    Rails.logger.error(@token_problem) if @token_problem
    retained = []
    Session.transaction do
      ApiCredential.configure!(@token_digest, @operator, revoked: revoked?(@operator))
      Oauth::Grant.retire_except!(@emails)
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

  private

    # A token that is too short is guessable, and one a header cannot carry can never match, so
    # either leaves the API disabled. The reason is logged by apply! once logging is available.
    def configure_token(token)
      return if token.empty?

      if token.length < MIN_TOKEN_LENGTH
        @token_problem = "DOGFOOD_API_TOKEN is refused: shorter than #{MIN_TOKEN_LENGTH} characters"
      elsif !token.match?(/\A#{TOKEN}\z/o)
        @token_problem = 'DOGFOOD_API_TOKEN is refused: characters outside the bearer set'
      else
        @token_digest = Digest::SHA256.hexdigest(token)
      end
    end
end
