# frozen_string_literal: true

# The single configured credential belongs to an address, not a disposable user ID. Keep these
# fingerprints across resets. Once retired, a fingerprint can never bind to another operator.
class ApiCredential < ApplicationRecord
  # A blank or unlisted operator stores nothing: that token was never active, so binding it to a
  # mistyped address would retire it for good. Credentials already active are still retired.
  def self.configure!(token_digest, operator, revoked:)
    active = where(revoked_at: nil)
    if token_digest && (operator.blank? || revoked)
      Rails.logger.warn('DOGFOOD_API_TOKEN is not enabled: DOGFOOD_OPERATOR_EMAIL is ' \
                        "#{operator.blank? ? 'blank' : 'not in PRIVATE_ACCESS_EMAILS'}")
    elsif token_digest
      credential = find_or_create_by!(token_digest:) do |record|
        record.operator_digest = Digest::SHA256.hexdigest(operator)
      end
      if credential.operator_digest == Digest::SHA256.hexdigest(operator)
        active = active.where.not(id: credential.id)
      end
    end
    active.find_each { it.update!(revoked_at: Time.current) }
  end
end
