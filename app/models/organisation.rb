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
  validate :personal_flag_is_fixed, on: :update
  validate :personal_name_is_fixed, on: :update
  before_destroy :refuse_to_destroy_personal, prepend: true

  def to_s = name

  # A card page renders this organisation's name, so a rename makes every one of those pages stale.
  # One entry on the organisation's own stream covers all of them, however many cards it has — see
  # Sync::Streams.
  #
  # Destroying needs nothing extra: `has_many :cards, dependent: :destroy` destroys each card
  # through the model, so every one signals for itself.
  # Guarded like Pipeline's: a blank id would name the stream `org:`, which nobody subscribes to,
  # and it would be appended and broadcast with no error and no log.
  def sync_streams(snapshot)
    id = snapshot[:id]
    return [] if id.blank?

    [Sync::Streams.for_organisation(id)]
  end

  private

    # The flag itself is the lock, so the lock cannot be picked. Without this, `personal: false`
    # unlocks the row in the same breath that the guards below check it — and the row is then an
    # ordinary organisation, renamable and destroyable, with `has_many :cards, dependent: :destroy`
    # behind it. Both directions: promoting a shared organisation would also collide with the
    # one-per-creator index, and a validation failure reads better than RecordNotUnique.
    def personal_flag_is_fixed
      return if !personal_changed?

      errors.add(:personal, :immutable)
    end

    # `personal_in_database`, never `personal?` — the latter is the value that has just been
    # ASSIGNED, and a guard that reads what the caller handed it is not a guard.
    #
    # Only the name, and only when it changes. Rejecting every update instead would fail a no-op
    # `save`, an autosave from an association, or any future column, with an error about renaming
    # that has nothing to do with what the caller was doing.
    def personal_name_is_fixed
      return if !personal_in_database
      return if !name_changed?

      errors.add(:base, :personal_immutable)
    end

    # `throw :abort` rather than a validation: `destroy` does not run validations, and the guard
    # has to hold for `destroy!`, for a console and for anything that cascades here.
    def refuse_to_destroy_personal
      return if !personal_in_database

      errors.add(:base, :personal_immutable)
      throw :abort
    end
end
