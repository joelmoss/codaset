# frozen_string_literal: true

class Project < ApplicationRecord
  strip_attributes collapse_spaces: true

  belongs_to :organisation
  has_many :cards, dependent: :nullify

  validates :name, presence: true

  def to_s = name
end
