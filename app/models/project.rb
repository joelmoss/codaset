# frozen_string_literal: true

class Project < ApplicationRecord
  include ModelConcerns::Syncable

  strip_attributes collapse_spaces: true

  belongs_to :organisation

  # :nullify issues a bare UPDATE with no callbacks, so the cards it detaches never signal for
  # themselves. `before_destroy` below is what covers them.
  has_many :cards, dependent: :nullify

  validates :name, presence: true, uniqueness: { scope: :organisation_id }

  # Detaching happens through update_all, which runs no callbacks, so the affected cards would
  # otherwise go silent — their detail pages would keep showing a project that no longer exists,
  # and the only cure would be a reload nobody knows they need. Signalling each card here is
  # bounded by the project's own size rather than the organisation's, and a project being deleted
  # is rare enough to pay for.
  #
  # `prepend: true` is load-bearing: `has_many dependent: :nullify` installs its own before_destroy,
  # and callbacks run in definition order, so without it the cards are already detached by the time
  # this looks for them and it signals nothing at all — silently, and the test that catches it is
  # the only thing between here and a stale page nobody can explain.
  before_destroy :signal_detached_cards, prepend: true

  def to_s = name

  # A card page renders this project's name, so a rename makes every one of those pages stale. One
  # entry on the project's own stream covers all of them — see Sync::Streams.
  def sync_streams(before:, after: nil)
    [Sync::Streams.for_project(after&.dig('id') || before['id'])]
  end

  private

    def signal_detached_cards
      cards.find_each { |card| Sync::Buffer.add(card, operation: :update) }
    end
end
