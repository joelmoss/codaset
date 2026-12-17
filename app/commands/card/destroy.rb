# frozen_string_literal: true

class Card::Destroy < Card::Command
  prop :title_digest, String

  # Browsers convert newlines to CRLF on submission, even in hidden fields.
  def self.title_digest(card) = Digest::SHA256.hexdigest(card.title_in_database)

  def perform
    lock_in_order!(cards: [@card])
    refuse!(:renamed_before_delete) if self.class.title_digest(@card) != @title_digest
    @card.destroy!
  end
end
