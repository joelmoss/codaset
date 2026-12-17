# frozen_string_literal: true

class Organisation < ApplicationRecord
  include ModelConcerns::Syncable

  strip_attributes collapse_spaces: true

  # Every user's own tenant, created with them. It is what "a personal card" means now that a card
  # always has an organisation, so it takes projects, workflows and boards like any other — the
  # only difference is that it cannot be renamed or deleted, because a user who lost theirs would
  # have nowhere for a card to live.
  PERSONAL_NAME = 'Personal'

  # Codaset's own organisation owns the templates (ADR 0004). Nobody created it, so it alone has
  # no creator, and nobody is a member of it.
  CODASET_NAME = 'Codaset'

  belongs_to :creator, class_name: 'User', inverse_of: :created_organisations, optional: true

  has_many :organisation_memberships, dependent: :destroy
  has_many :members, through: :organisation_memberships, source: :user
  has_many :projects, dependent: :destroy
  has_many :cards, dependent: :destroy

  # After projects and cards, which both point into these: destroying an organisation removes its
  # cards and projects first, then the workflows nothing references any more.
  has_many :workflows, dependent: :destroy

  # The workflow a card with no project starts on. Exactly one per organisation, enforced by a
  # partial unique index.
  has_one :default_workflow, -> { where(organisation_default: true) },
          class_name: 'Workflow', inverse_of: :organisation, dependent: nil

  validates :name, presence: true
  validates :creator, presence: true, if: -> { !codaset? }
  validates :starting_template, inclusion: { in: -> { Workflow::Template.keys.map(&:to_s) } },
                                allow_nil: true
  validate :personal_flag_is_fixed, on: :update
  validate :personal_name_is_fixed, on: :update
  # Every organisation has a workflow from the moment it exists, so a card filed in it always has
  # somewhere to start: a linked copy of a template (ADR 0004). Simple to-do for a personal one;
  # a new organisation picks one from the gallery as `starting_template`, Team kanban if not.
  attribute :starting_template, :string
  # Snapshot imports supply the organisation's own workflow instead of a gallery key.
  attr_writer :import_template

  after_create :create_default_workflow!, if: -> { !codaset? }
  # Both prepended, so they run before the dependents below, and the later one first: a personal
  # organisation is refused before anything is touched.
  before_destroy :delete_projects, prepend: true
  before_destroy :refuse_to_destroy_personal, prepend: true

  def to_s = name

  # Codaset's organisation, made the first time a template is needed.
  def self.codaset
    find_by(codaset: true) || create!(name: CODASET_NAME, codaset: true)
  rescue ActiveRecord::RecordNotUnique
    find_by!(codaset: true)
  end

  # Is this user one of the organisation's admins (ADR 0004)? In a personal organisation the user
  # is always the admin, so that is derived rather than stored.
  def admin?(user) = membership_of(user)&.then { personal? || it.admin? } || false

  # May this user change the organisation's workflows and who holds their roles? An admin may, and
  # so may every member once `members_manage_workflows` opens it to them.
  def manages_workflows?(user)
    membership = membership_of(user)
    return false if membership.nil?

    personal? || members_manage_workflows? || membership.admin?
  end

  # A card page renders this organisation's name, so a rename makes every one of those pages stale.
  # One entry on the organisation's own stream covers all of them, however many cards it has — see
  # Sync::Streams.
  #
  # Destroying needs nothing extra: `has_many :cards, dependent: :destroy` destroys each card
  # through the model, so every one signals for itself.
  # Guarded like Project's: a blank id would name the stream `org:`, which nobody subscribes to,
  # and it would be appended and broadcast with no error and no log.
  def sync_streams(snapshot)
    id = snapshot[:id]
    return [] if id.blank?

    [Sync::Streams.for_organisation(id)]
  end

  private

    def membership_of(user) = user && organisation_memberships.find_by(user:)

    def create_default_workflow!
      if @import_template && !personal?
        return @import_template.create_for!(organisation: self, organisation_default: true)
      end

      key = personal? ? :simple_todo : (starting_template.presence || :team_kanban)
      result = Workflows::LinkCopy.call(workflow: Workflow::Template.fetch(key).workflow,
                                        organisation: self, actor: nil, organisation_default: true)
      raise ActiveRecord::RecordNotSaved.new(result.message, self) if result.refused?
    end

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

    # A project with cards cannot be destroyed past Projects::Destroy (Project's `has_many :cards`
    # restricts), so each goes through it: its cards are detached under the one lock order, then
    # destroyed with the organisation below. Codaset is the actor — whoever may delete the
    # organisation may delete its projects, so no actor's permission narrows that. Each project
    # takes its locks in its own ledger, so there is no order across projects: a writer that holds
    # one project's rows while wanting another's can deadlock with this, and Postgres aborts one of
    # the two. That is the exposure the old `dependent: :destroy` cascade had, and an organisation
    # being deleted is rare enough to accept it.
    def delete_projects
      projects.find_each do |project|
        result = Projects::Destroy.call(project:, actor: nil)
        raise ActiveRecord::RecordNotDestroyed.new(result.message, self) if result.refused?
      end
    end

    # `throw :abort` rather than a validation: `destroy` does not run validations, and the guard
    # has to hold for `destroy!`, for a console and for anything that cascades here.
    def refuse_to_destroy_personal
      return if !personal_in_database

      errors.add(:base, :personal_immutable)
      throw :abort
    end
end
