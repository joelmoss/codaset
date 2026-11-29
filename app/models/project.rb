# frozen_string_literal: true

class Project < ApplicationRecord
  include ModelConcerns::Syncable

  strip_attributes collapse_spaces: true

  belongs_to :organisation

  # :nullify issues a bare UPDATE with no callbacks, so the cards it detaches never signal for
  # themselves. `before_destroy` below is what covers them.
  has_many :cards, dependent: :nullify

  # The workflows this project uses: one or more, never none (ADR 0004). Each card in the project
  # is on one of them. Workflows belong to the organisation, so destroying a project leaves them,
  # and its cards' statuses, exactly where they were.
  has_many :project_workflows, dependent: :delete_all
  has_many :workflows, through: :project_workflows

  # The workflow new cards in this project start on, unless the person picks another it uses.
  belongs_to :default_workflow, class_name: 'Workflow', inverse_of: false

  validates :name, presence: true, uniqueness: { scope: :organisation_id }
  validate :default_workflow_belongs_to_organisation
  validate :default_workflow_is_used, on: :update

  before_validation :default_to_organisation_workflow, on: :create
  before_create :share_default_workflow
  # A new project uses its default from the start, so it never has no workflow.
  after_create { project_workflows.create!(workflow: default_workflow) }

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

  # Whether this project uses the workflow. Reads the loaded association when there is one.
  def uses?(workflow) = workflow && project_workflows.any? { it.workflow_id == workflow.id }

  def to_s = name

  # A card page renders this project's name, so a rename makes every one of those pages stale. One
  # entry on the project's own stream covers all of them — see Sync::Streams.
  #
  # Boards render it too — the organisation-wide board on every card, a project's board and its
  # Overview in their headings — but Sync::BoardChannel takes no parameters and streams only its
  # viewer's organisation board streams, so a board never hears `project:<id>`. The rename signals
  # the organisation's board stream as well, as a workflow edit and Projects::Command do: one more
  # entry, and every board in the organisation refetches, which for something as rare as a rename
  # costs less than giving the channel a per-page stream set to authorise and keep current.
  #
  # Guarded: a blank id would name the stream `project:`, which nobody subscribes to, and it would
  # be appended and broadcast with no error and no log.
  def sync_streams(snapshot)
    id = snapshot[:id]
    return [] if id.blank?

    organisation_id = snapshot[:organisation_id]
    board = organisation_id.present? ? [Sync::Streams.for_organisation_board(organisation_id)] : []
    [Sync::Streams.for_project(id), *board]
  end

  private

    def signal_detached_cards
      cards.find_each { |card| Sync::Buffer.add(card, operation: :update) }
    end

    # The default was read and validated before any lock, and an archive of it hands over only the
    # projects it can see — which this is not, until it commits. So creation shares the default, in
    # the one lock order (LockOrder, ADR 0005), and checks it is live under that lock: an archive
    # that went first has committed, and this is refused (`workflow_changed`) rather than created
    # on a workflow no card can be placed on; one that comes after waits, then finds this project
    # and hands it over with the rest. Refused rather than moved to the organisation's new default:
    # sharing that one as well, once this is held, could break the order. In the model, so every
    # creation path takes it.
    def share_default_workflow
      workflow = Workflow.find(default_workflow_id)
      LockOrder.lock!(shared: [workflow])
      return if workflow.archived_at.nil?

      errors.add(:base, :workflow_changed)
      raise ActiveRecord::RecordInvalid, self
    end

    def default_to_organisation_workflow
      self.default_workflow ||= organisation&.default_workflow
    end

    def default_workflow_belongs_to_organisation
      return if default_workflow.nil? || default_workflow.organisation_id == organisation_id

      errors.add(:default_workflow, :organisation_mismatch)
    end

    def default_workflow_is_used
      return if default_workflow.nil? || project_workflows.exists?(workflow: default_workflow)

      errors.add(:default_workflow, :not_used)
    end
end
