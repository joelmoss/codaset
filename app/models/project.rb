# frozen_string_literal: true

class Project < ApplicationRecord
  include ModelConcerns::Syncable

  strip_attributes collapse_spaces: true

  belongs_to :organisation

  # :nullify issues a bare UPDATE with no callbacks, so the cards it detaches never signal for
  # themselves. `before_destroy` below is what covers them.
  has_many :cards, dependent: :nullify

  # The workflow new cards in this project start on. A project uses exactly this one workflow
  # for now; using several, with this as the default among them, is a later slice (ADR 0004).
  # Workflows belong to the organisation, so destroying a project leaves its workflow, and its
  # cards' statuses, exactly where they were.
  belongs_to :default_workflow, class_name: 'Workflow', inverse_of: false

  validates :name, presence: true, uniqueness: { scope: :organisation_id }
  validate :default_workflow_belongs_to_organisation

  before_validation :default_to_organisation_workflow, on: :create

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

  # The workflows a card in this project may be on. One for now.
  def workflows = [default_workflow]

  def to_s = name

  # A card page renders this project's name, so a rename makes every one of those pages stale. One
  # entry on the project's own stream covers all of them — see Sync::Streams.
  # Guarded: a blank id would name the stream `project:`, which nobody subscribes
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

    def default_to_organisation_workflow
      self.default_workflow ||= organisation&.default_workflow
    end

    def default_workflow_belongs_to_organisation
      return if default_workflow.nil? || default_workflow.organisation_id == organisation_id

      errors.add(:default_workflow, :organisation_mismatch)
    end
end
