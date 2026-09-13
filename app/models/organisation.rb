# frozen_string_literal: true

class Organisation < ApplicationRecord
  include ModelConcerns::Syncable

  strip_attributes collapse_spaces: true

  belongs_to :creator, class_name: 'User', inverse_of: :created_organisations

  has_many :organisation_memberships, dependent: :destroy
  has_many :members, through: :organisation_memberships, source: :user
  has_many :projects, dependent: :destroy
  has_many :cards, dependent: :destroy

  validates :name, presence: true

  def to_s = name

  # A card page renders this organisation's name, so a rename makes every one of those pages stale.
  # One entry on the organisation's own stream covers all of them, however many cards it has — see
  # Sync::Streams.
  #
  # Destroying needs nothing extra: `has_many :cards, dependent: :destroy` destroys each card
  # through the model, so every one signals for itself.
  def sync_streams(before:, after: nil)
    [Sync::Streams.for_organisation(after&.dig('id') || before['id'])]
  end
end
