# frozen_string_literal: true

class Project < ApplicationRecord
  belongs_to :organisation

  validates :name, presence: true

  def to_s = name
end
