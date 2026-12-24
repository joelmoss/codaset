# frozen_string_literal: true

class Dataset < ApplicationRecord
  def self.current = first
  def self.disposable? = Rails.env.local?
end
