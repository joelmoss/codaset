# frozen_string_literal: true

# A receipt and its write commit together. PostgreSQL's unique index makes a simultaneous retry
# wait for the first writer, then read its receipt or take its place if it rolled back.
class ApiMutation < ApplicationRecord
  class KeyConflict < StandardError
  end

  # A reset replaced the dataset (and its users) after the request read it.
  class StaleDataset < StandardError
  end

  belongs_to :actor, class_name: 'User', inverse_of: false
  belongs_to :dataset

  def self.run(actor:, dataset:, operation:, key:, target:, body:)
    fingerprint = Digest::SHA256.hexdigest([target, canonical(body)].to_json)
    result = nil
    transaction(requires_new: true) do
      receipt = begin
        create_or_find_by!(actor:, dataset:, operation:, key:) do |record|
          record.fingerprint = fingerprint
        end
      rescue ActiveRecord::InvalidForeignKey
        raise StaleDataset
      end
      raise KeyConflict if receipt.fingerprint != fingerprint

      # A preview waits for competing writes too, then rolls back its own receipt with the work.
      if body['dry_run']
        result = yield.merge(undo_token: nil)
        raise ActiveRecord::Rollback
      end

      receipt.update!(result: yield) if receipt.previously_new_record?
      result = receipt.result
    end
    result
  end

  def self.canonical(value)
    case value
    when Hash then value.sort.to_h.transform_values { canonical(it) }
    when Array then value.map { canonical(it) }
    else value
    end
  end
  private_class_method :canonical
end
