# frozen_string_literal: true

# A named set of statuses a card moves through, with the outcomes it can be closed with. Owned by
# one organisation; a personal workflow is simply one owned by a user's personal organisation. See
# ADR 0004 and the Workflows section of CONTEXT.md.
#
# A card's position is one of these statuses, recorded as the status id in `transitions.to_state`
# (see Card). Movement is free by default; a restricted workflow allows only its `allowed_moves`.
# Statuses add entry rules (roles, an assignee) and card limits. All of it is judged in one place,
# on the server — Workflow::Rules, per ADR 0003.
#
# Statuses, outcomes and workflows are archived, never destroyed, so history can still name them.
class Workflow < ApplicationRecord
  include ModelConcerns::Syncable

  strip_attributes collapse_spaces: true

  belongs_to :organisation

  # A linked copy's source: the workflow in another organisation it was copied from, whose changes
  # are offered to it as updates (ADR 0004). Nullified if the source is destroyed with its
  # organisation; the copy stays linked, because `source_version` is what says so.
  belongs_to :source, class_name: 'Workflow', optional: true, inverse_of: :linked_copies
  has_many :linked_copies, class_name: 'Workflow', foreign_key: :source_id, inverse_of: :source,
                           dependent: :nullify
  # Prepended, so it runs before `dependent: :nullify` unlinks the copies: after that, the
  # organisations whose editors render this source can no longer be found (`sync_streams`).
  before_destroy(prepend: true) { @copy_organisation_ids = copy_organisation_ids }

  # Allowed moves and roles before statuses: both point into them, and `dependent:` runs in
  # declaration order.
  has_many :allowed_moves, dependent: :destroy, inverse_of: :workflow
  has_many :roles, dependent: :destroy, inverse_of: :workflow
  has_many :stages, -> { order(:position, :id) }, dependent: :destroy, inverse_of: :workflow
  has_many :statuses, dependent: :destroy, inverse_of: :workflow
  has_many :outcomes, dependent: :destroy, inverse_of: :workflow
  has_many :project_workflows, dependent: :destroy
  has_many :projects, through: :project_workflows
  has_many :events, -> { newest_first }, class_name: 'WorkflowEvent', dependent: :destroy,
                                         inverse_of: :workflow

  # Free: any status reaches any other. Restricted: only the moves in `allowed_moves`.
  enum :movement, { free: 0, restricted: 1 }, validate: true

  # Who may make a linked copy: nobody outside the organisation, the organisations its members
  # belong to, or anyone (ADR 0004).
  enum :sharing, { private: 0, organisations: 1, public: 2 }, prefix: true, validate: true

  scope :active, -> { where(archived_at: nil) }

  # The workflows `user` may link into an organisation other than their own: public ones, and those
  # shared with the organisations of their members when the user is one of those members.
  scope :copyable_by, lambda { |user|
    active.where(sharing: :public)
          .or(active.where(sharing: :organisations, organisation_id: user.organisation_ids))
  }

  validates :name, presence: true

  def to_s = name

  # A linked copy can't be edited, except for what is per organisation (ADR 0004).
  def linked? = !source_version.nil?

  # Is a newer version of the source waiting for this copy? Only while the source is still live
  # and shared: a linked copy outlives its source, but stops being offered its changes.
  def update_offered?
    linked? && source.present? && source.offers_updates? && source.version > source_version
  end

  def offers_updates? = archived_at.nil? && !sharing_private?

  # May `user` make a linked copy of this workflow (into an organisation they belong to)? A nil
  # user is Codaset itself, which links public workflows — the templates — into new organisations.
  def copyable_by?(user)
    return false if archived_at
    return sharing_public? if user.nil?

    sharing_public? || (sharing_organisations? && organisation.members.exists?(user.id))
  end

  # Every board in the organisation renders from its workflows, and the editor too, and both
  # listen to the organisation's board stream. Card pages render what the workflow allows in
  # their panel (Card::Actions) but deliberately do not listen to the board stream, which every
  # drop bumps; they listen to the organisation's own stream, so an edit signals that as well.
  # Edits are rare, so the card pages refetching on one costs little.
  #
  # A linked copy's editor renders this workflow too, when it is the copy's source — its name, its
  # version and whether it still offers updates (Components::Workflow::Editor::Link) — but it hears
  # only its viewer's organisation board streams (Sync::BoardChannel takes no parameters), and its
  # viewers need not belong to this organisation. So every write to a source also signals the board
  # stream of each organisation holding a live copy of it: one query and one entry per such
  # organisation, so a change to a template signals every organisation using it, once each.
  def sync_streams(snapshot)
    organisation_id = snapshot[:organisation_id]
    return [] if organisation_id.blank?

    [Sync::Streams.for_organisation_board(organisation_id),
     Sync::Streams.for_organisation(organisation_id),
     *copy_boards]
  end

  # Where a new card on this workflow starts: the first live status in board order. With a Triage
  # status that is the Triage one, because definitions put it first; without one (Simple to-do,
  # Team kanban) it is the first column.
  def entry_status = statuses.active.in_board_order.first

  # The categories a card in each category falls back through when it changes workflow and this
  # one has none of its own: the prototype's mapStatus.
  CATEGORY_FALLBACKS = {
    'triage' => %w[triage not_started in_progress],
    'not_started' => %w[not_started triage in_progress],
    'in_progress' => %w[in_progress not_started],
    'waiting' => %w[waiting in_progress not_started],
    'done' => %w[done]
  }.freeze

  # Where a card in `status` (of any workflow) lands on this one when nobody picks: the first live
  # status of its category, else of the nearest category, and the last Done for a Done card — the
  # end of the workflow, not the end of its first stage. The entry status when nothing matches.
  # Every system move between workflows uses it, and every picker preselects it.
  def status_matching(status, live: statuses.active.in_board_order.to_a)
    CATEGORY_FALLBACKS.fetch(status&.category, []).each do |category|
      hits = live.select { it.category == category }
      return category == 'done' ? hits.last : hits.first if hits.any?
    end
    live.first
  end

  # Builds a workflow for the organisation from one of Workflow::Template's definitions.
  def self.create_from_template!(key, organisation:, organisation_default: false)
    Workflow::Template.fetch(key).create_for!(organisation:, organisation_default:)
  end

  private

    # The board streams of the organisations holding a live linked copy of this workflow — as they
    # were before a destroy unlinked them, when it is one.
    def copy_boards
      (@copy_organisation_ids || copy_organisation_ids)
        .map { Sync::Streams.for_organisation_board(it) }
    end

    def copy_organisation_ids
      return [] if id.nil?

      Workflow.active.where(source_id: id).distinct.pluck(:organisation_id)
    end
end
