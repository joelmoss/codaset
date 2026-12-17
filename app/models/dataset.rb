# frozen_string_literal: true

# Reset clears this row with the old cards, in the same transaction as the new import.
class Dataset < ApplicationRecord
  def self.current = first
end
