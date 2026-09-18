# frozen_string_literal: true

class Project < ApplicationRecord
  include ModelConcerns::Syncable

  strip_attributes collapse_spaces: true

  belongs_to :organisation

  # :nullify issues a bare UPDATE with no callbacks, so the cards it detaches never signal for
  # themselves. `before_destroy` below is what covers them.
  has_many :cards, dependent: :nullify

  # A project owns its workflow. Destroying it takes the pipelines with it, which is the one place
  # a pipeline row is ever really deleted — see Pipeline for why nothing else does.
  has_many :pipelines, dependent: :destroy

  validates :name, presence: true, uniqueness: { scope: :organisation_id }

  # Every project starts with the built-in sequence, copied rather than referenced, so editing one
  # project's workflow cannot reshape anybody else's.
  after_create :copy_system_pipelines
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
  # Runs before `dependent: :nullify` detaches the cards and before the pipelines cascade away.
  # A card left pointing at a destroyed pipeline has its position nullified by the FK, which would
  # leave it in a lane with no pipeline — the one pairing the model forbids.
  # Both prepend, and prepending reverses: the one declared LAST runs FIRST. Drain has to go
  # before the signal so each card is already in triage when its signal is buffered.
  before_destroy :signal_detached_cards, prepend: true
  before_destroy :drain_pipelines, prepend: true

  def to_s = name

  # A card page renders this project's name, so a rename makes every one of those pages stale. One
  # entry on the project's own stream covers all of them — see Sync::Streams.
  # Guarded like Pipeline's: a blank id would name the stream `project:`, which nobody subscribes
  # to, and it would be appended and broadcast with no error and no log.
  def sync_streams(snapshot)
    id = snapshot[:id]
    return [] if id.blank?

    [Sync::Streams.for_project(id)]
  end

  private

    def signal_detached_cards
      cards.find_each { |card| Sync::Buffer.add(card, operation: :update) }
    end

    def drain_pipelines
      pipelines.active.each { it.drain_and_archive!(actor: Current.user) }
    end

    def copy_system_pipelines
      Pipeline.system.in_order.each do |template|
        pipelines.create!(name: template.name, position: template.position)
      end
    end
end
