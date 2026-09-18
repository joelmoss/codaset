# frozen_string_literal: true

class Organisation < ApplicationRecord
  include ModelConcerns::Syncable

  strip_attributes collapse_spaces: true

  # Every user's own tenant, created with them. It is what "a personal card" means now that a card
  # always has an organisation, so it takes projects, pipelines and boards like any other — the
  # only difference is that it cannot be renamed or deleted, because a user who lost theirs would
  # have nowhere for a card to live.
  PERSONAL_NAME = 'Personal'

  belongs_to :creator, class_name: 'User', inverse_of: :created_organisations

  has_many :organisation_memberships, dependent: :destroy
  has_many :members, through: :organisation_memberships, source: :user
  has_many :projects, dependent: :destroy
  has_many :cards, dependent: :destroy

  validates :name, presence: true
  validate :personal_organisations_are_immutable, on: :update
  before_destroy :refuse_to_destroy_personal, prepend: true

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

  private

    # Create-only, exactly as Pipeline's system set is: the row has to be writable once to exist.
    def personal_organisations_are_immutable
      return if !personal?

      errors.add(:base, :personal_immutable)
    end

    # `throw :abort` rather than a validation: `destroy` does not run validations, and the guard
    # has to hold for `destroy!`, for a console and for anything that cascades here.
    def refuse_to_destroy_personal
      return if !personal?

      errors.add(:base, :personal_immutable)
      throw :abort
    end
end
