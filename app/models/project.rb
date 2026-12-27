# frozen_string_literal: true

class Project < ApplicationRecord
  include ModelConcerns::Syncable

  strip_attributes collapse_spaces: true

  belongs_to :organisation

  # Deleting a project detaches its cards, and that is Projects::Destroy's to do: under the one lock
  # order, as a step in each card's history, signalled. Anything else destroying a project that
  # still has cards raises here, rather than detaching them past all of that (ADR 0005).
  has_many :cards, dependent: :restrict_with_exception

  # The workflows this project uses: one or more, never none (ADR 0004). Each card in the project
  # is on one of them. Workflows belong to the organisation, so destroying a project leaves them,
  # and its cards' statuses, exactly where they were.
  has_many :project_workflows, dependent: :delete_all
  has_many :workflows, through: :project_workflows

  # Members made admins of this project alone (`admin?`).
  has_many :project_admins, dependent: :delete_all

  # The workflow new cards in this project start on, unless the person picks another it uses.
  belongs_to :default_workflow, class_name: 'Workflow', inverse_of: false

  # What its cards' numbers start with, the CODA in CODA-12 (ProjectCode).
  normalizes :code, with: ->(code) { code.strip.upcase }

  validates :name, presence: true, uniqueness: { scope: :organisation_id }
  validates :code, format: { with: ProjectCode::FORMAT }
  validate :code_is_free, if: :code_changed?
  validate :default_workflow_belongs_to_organisation
  validate :default_workflow_is_used, on: :update

  before_validation :default_to_organisation_workflow, on: :create
  before_validation :default_to_suggested_code, on: :create
  before_create :share_default_workflow
  # A new project uses its default from the start, so it never has no workflow.
  after_create { project_workflows.create!(workflow: default_workflow) }

  after_save :keep_code, if: :saved_change_to_code?

  # Whether this project uses the workflow. Reads the loaded association when there is one.
  def uses?(workflow) = workflow && project_workflows.any? { it.workflow_id == workflow.id }

  # Is this user an admin of the project: made one of it (Projects::SetAdmin), or an admin of its
  # organisation, who is one of every project? An admin changes its settings and may delete it.
  def admin?(user) = organisation.admin?(user) || project_admins.held_by(user).exists?

  # May this user change which of the organisation's workflows the project uses? The workflows
  # themselves are the organisation's (Organisation#manages_workflows?).
  def manages_workflows?(user) = organisation.manages_workflows?(user) || admin?(user)

  def to_s = name

  # A card page renders this project's name, so a rename makes every one of those pages stale. One
  # entry on the project's own stream covers all of them — see Sync::Streams.
  #
  # Boards render it too — the organisation-wide board on every card, a project's board and its
  # own page in their headings — but Sync::BoardChannel takes no parameters and streams only its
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

    def default_to_suggested_code
      self.code = ProjectCode.suggest(name, organisation:) if code.blank? && organisation
    end

    def code_is_free
      errors.add(:code, :taken) if organisation && !ProjectCode.free?(code, project: self)
    end

    # The unique index has the last word on two projects taking one code at once.
    def keep_code
      codes = ProjectCode.where(organisation_id:, project_id: id, code:)
      codes.create! if codes.none?
    rescue ActiveRecord::RecordNotUnique
      errors.add(:code, :taken)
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
