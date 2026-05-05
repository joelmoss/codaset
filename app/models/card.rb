# frozen_string_literal: true

class Card < ApplicationRecord
  validates :title, presence: true

  def to_s = title
end
