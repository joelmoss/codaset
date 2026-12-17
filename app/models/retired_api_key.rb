# frozen_string_literal: true

# The configured operator keeps their address across imports, but not their user UUID.
# Keep only enough to refuse a committed retry, never the discarded response or raw key.
class RetiredApiKey < ApplicationRecord
  def self.retire_all!
    ApiMutation.in_batches do |batch|
      keys = batch.joins(:actor).pluck('users.email_address', :operation, :key)
      keys.each { |parts| create!(digest: digest(*parts)) }
    end
  end

  def self.used?(actor, operation, key)
    exists?(digest: digest(actor.email_address, operation, key))
  end

  def self.digest(email, operation, key)
    Digest::SHA256.hexdigest([email, operation, key].to_json)
  end
  private_class_method :digest
end
