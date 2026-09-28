# frozen_string_literal: true

module Broker
  # One Mac sign-in, from the moment the GitHub callback succeeds (and any account link is done)
  # until the browser's result page reads it (eng R35, R37). Held in `Broker.cache` for 10 minutes.
  #
  #   pending --Mac redeems its loopback code--> redeemed
  #   redeemed --Mac stored its key and sent "complete"--> completed
  #   pending | redeemed --redemption refused--> failed(cause)
  #
  # completed and failed are terminal, so a late or replayed request cannot flip a finished
  # sign-in. The result page says "Workroom is signed in" only for completed, and only to the
  # browser that started it: the attempt stores that browser's nonce (a signed cookie), so a link
  # opened elsewhere shows the expired page. Nothing personal travels in the URL.
  class SignInAttempt
    TTL = 10.minutes
    STATES = %w[pending redeemed completed failed].freeze
    TERMINAL = %w[completed failed].freeze

    attr_reader :id, :user_id, :login, :email, :nonce, :state, :cause, :created_at

    def self.create!(user:, login:, nonce:)
      new(id: SecureRandom.urlsafe_base64(16), user_id: user.id, login:,
          email: user.email_address, nonce:, state: 'pending', created_at: Time.current.to_i)
        .tap(&:save!)
    end

    def self.find(id)
      return if id.blank?

      data = Broker.cache.read(key(id))
      new(**data.symbolize_keys) if data
    end

    def self.key(id) = "broker:sign_in_attempt:#{id}"

    def initialize(id:, user_id:, login:, email:, nonce:, state:, created_at:, cause: nil)
      @id = id
      @user_id = user_id
      @login = login
      @email = email
      @nonce = nonce
      @state = state
      @cause = cause
      @created_at = created_at
    end

    STATES.each { |name| define_method(:"#{name}?") { state == name } }

    def terminal? = TERMINAL.include?(state)

    def for_browser?(browser_nonce)
      browser_nonce.present? && ActiveSupport::SecurityUtils.secure_compare(nonce, browser_nonce)
    end

    def redeem! = move!('redeemed', from: %w[pending])

    def complete! = move!('completed', from: %w[redeemed])

    def fail!(cause) = move!('failed', from: %w[pending redeemed], cause:)

    def save!
      Broker.cache.write(self.class.key(id), to_h, expires_in: TTL)
    end

    def to_h
      { id:, user_id:, login:, email:, nonce:, state:, cause:, created_at: }
    end

    private

      # Returns the attempt, or nil (changing nothing) when it is not in one of `from`.
      def move!(to, from:, cause: nil)
        return if from.exclude?(state)

        @state = to
        @cause = cause
        save!
        self
      end
  end
end
