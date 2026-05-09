# frozen_string_literal: true

class Organisation < ApplicationRecord
  strip_attributes collapse_spaces: true

  belongs_to :creator, class_name: 'User', inverse_of: :created_organisations

  has_many :organisation_memberships, dependent: :destroy
  has_many :members, through: :organisation_memberships, source: :user
  has_many :projects, dependent: :destroy
  has_many :cards, dependent: :destroy

  validates :name, presence: true

  def to_s = name
end
