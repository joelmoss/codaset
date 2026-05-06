# frozen_string_literal: true

class Card < ApplicationRecord
  belongs_to :project, optional: true

  validates :title, presence: true

  def to_s = title
end
