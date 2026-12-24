# frozen_string_literal: true

class Dataset < ApplicationRecord
  def self.current = first

  # Production's data is not, though it can be replaced once (Dogfood::Reset).
  def self.disposable? = Rails.env.local?
end
