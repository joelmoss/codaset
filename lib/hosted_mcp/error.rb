# frozen_string_literal: true

module HostedMcp
  # A Codaset failure in the shape the stdio server reports: an exit class, a stable code and the
  # next step. Exit classes match the CLI so both servers give the same guidance.
  class Error < StandardError
    NEXT = {
      1 => 'Check the server response and CLI version.',
      2 => 'See --help for usage.',
      3 => 'Set CODASET_TOKEN to a valid credential.',
      4 => 'Check the card number, reference or UUID and your access.',
      5 => 'Check your scopes and membership.',
      6 => 'Check the input and available actions.',
      7 => 'Read the current data again before making changes.',
      8 => 'Check CODASET_HOST and retry later.'
    }.freeze
    STATUS_EXITS = { 401 => 3, 404 => 4, 403 => 5, 422 => 6, 409 => 7, 429 => 8, 408 => 8 }.freeze

    attr_reader :exit_code, :code
    attr_accessor :next_step, :retryable, :idempotency_key, :candidates, :review

    def initialize(exit_code, code, message)
      super(message)
      @exit_code = exit_code
      @code = code
      @retryable = exit_code == 8
      @next_step = NEXT[exit_code].to_s
      return if code != 'stale_dataset'

      @next_step = 'Discard IDs, cursors and Undo tokens. Read context and the target again. ' \
                   'Start a new operation with a new key.'
    end

    def self.invalid(message) = new(2, 'invalid_arguments', message)
    def self.invalid_response = new(1, 'invalid_response', 'Unexpected response from Codaset.')
    def self.stale_dataset = new(7, 'stale_dataset', 'The Codaset dataset changed.')

    def self.from_response(status, body)
      exit_code = status >= 500 ? 8 : STATUS_EXITS.fetch(status, 1)
      reason = Rack::Utils::HTTP_STATUS_CODES[status]
      failure = new(exit_code, 'http_error', reason ? "#{status} #{reason}" : status.to_s)
      error = body['error'] if body.is_a?(Hash)
      return failure if !error.is_a?(Hash)

      code, message = error.values_at('code', 'message')
      if !(code.is_a?(String) && !code.empty? && message.is_a?(String) && !message.empty?)
        return failure
      end

      new(exit_code, code, message).tap do |failure|
        failure.retryable = error['retryable'] == true
        failure.needs_review(error)
      end
    end

    # Only a person can confirm, on the page the server named.
    def needs_review(error)
      return if !error['review_url'].is_a?(String)

      self.review = error.slice('review_url', 'cards')
      self.next_step = "A person must review and finish this at #{error['review_url']} " \
                       'Do not try to confirm it another way.'
    end

    def keep_key(key)
      self.idempotency_key = key
      self.next_step = "Check the result. Retry only the identical request with key #{key}."
    end

    def to_h
      { 'code' => code, 'message' => message, 'retryable' => retryable,
        'next' => next_step, 'idempotency_key' => idempotency_key, **review.to_h }.compact
    end
  end
end
