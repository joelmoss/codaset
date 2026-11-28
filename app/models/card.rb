# frozen_string_literal: true

class Card < ApplicationRecord
  self.inheritance_column = 'nuffin' # STI not used, and `type` is used for the field type.

  include ModelConcerns::Stateful
  include ModelConcerns::Syncable

  strip_attributes collapse_spaces: true

  enum :type, { bug: 0, feature: 1, chore: 2 }, validate: true

  belongs_to :creator, class_name: 'User', inverse_of: :created_cards
  belongs_to :assignee, class_name: 'User', optional: true, inverse_of: :assigned_cards
  belongs_to :organisation
  belongs_to :project, optional: true

  # Who closed it. No inverse: nobody asks a user for the cards they have closed, and declaring one
  # would put a collection on User that nothing reads.
  belongs_to :closed_by, class_name: 'User', optional: true, inverse_of: false

  # Why it was closed. Belongs to the card's workflow; nil while the card is open.
  belongs_to :outcome, optional: true

  # A card's position is one STATUS in a workflow (ADR 0004). The status id is what Stateful
  # records in `transitions.to_state`, so the history of a card is the list of statuses it moved
  # through, and the workflow it is on is the one its status belongs to.
  #
  # Movement is free for now: every live status of the card's workflow reaches every other, itself
  # included — see `resolved_state_graph`. Restricted movement and entry rules come later, and live
  # on the server only (ADR 0003).
  #
  # Closing is orthogonal to position: a closed card keeps its status, and reopening changes
  # nothing else. A card in a Done status is not closed; closing, with an outcome, is what says a
  # card is finished with.

  # The attributes a person edits on the card FORM. Three modules need this set and none of them
  # can derive it from the schema: the controller permits it, the form embeds a baseline of it so
  # a write can tell an edit from an untouched field, and the Lock channel allowlists it so a
  # field somebody is typing in can be marked busy. They were three separate literals, agreeing by
  # hand, with Lock's deliberately carrying `state` on top. Nothing checked them against each other,
  # and both ways of drifting fail silently: a field missing from the baseline clobbers a concurrent
  # edit, and one missing from the Lock list is edited with no marker.
  #
  # Form-rendered is the boundary, not person-edited. `state` and `outcome_id` are edited too, by
  # the show page's own affordances rather than by this form — which is why Lock names `state` on
  # top of this set, and why the form baseline cannot (see Components::Card::Resource::Form).
  #
  # ADDING A FIELD HERE MAKES IT MASS-ASSIGNABLE. One of the three readers is the controller's
  # `params.expect` allowlist, so a field added for a rendering reason is writable by any POST or
  # PATCH in the same edit, with no second review. That is the price of the set being shared, and
  # it is the reason the members that matter carry their own validations — see
  # `organisation_id_authorised_for_current_user`, `organisation_is_fixed`,
  # `project_matches_organisation` and `assignee_belongs_to_organisation` below. A new member
  # needs the same treatment before it goes in.
  EDITABLE_ATTRIBUTES = %i[title type description organisation_id project_id assignee_id].freeze

  # No class-level initial state or graph: both depend on the card's workflow. See `initial_state`
  # and `resolved_state_graph`.
  stateful initial: nil, graph: {}

  # The columns `with_current_status` selects the current status into.
  STATUS_ALIASES = {
    name: 'preloaded_status_name',
    stage_name: 'preloaded_stage_name',
    category: 'preloaded_status_category',
    colour: 'preloaded_status_colour'
  }.freeze

  # `with_current_state` folds the status id into the row; this adds what a list renders of the
  # status itself — its name, its stage's name and its category — so a list badging every row
  # costs one query rather than two per card.
  #
  # `::text` on the status side: `to_state` is a string column, shared with every other Stateful
  # host, and casting it to uuid instead would fail on their rows.
  scope :with_current_status, lambda {
    with_current_state
      .joins('LEFT OUTER JOIN statuses ON statuses.id::text = transitions.to_state')
      .joins('LEFT OUTER JOIN stages ON stages.id = statuses.stage_id')
      .select("statuses.name AS #{STATUS_ALIASES[:name]}",
              "stages.name AS #{STATUS_ALIASES[:stage_name]}",
              "statuses.category AS #{STATUS_ALIASES[:category]}",
              "statuses.colour AS #{STATUS_ALIASES[:colour]}")
  }

  # Cards the given user may read and write: anything in an organisation they belong to. That is
  # the whole rule, because every card has an organisation — a card nobody filed anywhere belongs
  # to its creator's personal one, which they are the only member of. See Organisation.
  scope :visible_to, ->(user) { where(organisation_id: user.organisation_ids) }

  # Cards whose current status is this one. Every card records a transition when it is created, so
  # this is an ordinary inner join. Returns a relation that stays countable: the board reads a
  # column's total off it once the page is full.
  scope :at_status, lambda { |status|
    joins(:transitions).merge(Transition.most_recent.where(to_state: status.id))
  }

  # Cards whose current status is in this category, whatever workflow they are on — the Triage tab.
  # A subquery rather than a join, so a list can still add `with_current_status`, which joins the
  # same two tables for its own reasons.
  scope :in_category, lambda { |category|
    status_ids = Status.where(category:).select(Arel.sql('statuses.id::text'))
    where(id: Transition.most_recent.where(stateable_type: 'Card', to_state: status_ids)
                        .select(:stateable_id))
  }

  # Folds the status id into the row for a relation that already joins transitions — which
  # `at_status` does. Chain it last: a custom SELECT cannot be counted in SQL, so `at_status` stays
  # plain until a caller has finished counting.
  scope :selecting_current_state, lambda {
    select("#{table_name}.*, transitions.to_state AS #{CURRENT_STATE_ALIAS}")
  }

  # A card nobody filed anywhere is a personal card, so the creator's own organisation is the
  # default rather than a special case. Before validation so `organisation_id_authorised_for_
  # current_user` and `project_matches_organisation` both judge the value that will be saved: a
  # card handed a project but no organisation still fails on `organisation_mismatch`, which is
  # the honest answer.
  before_validation :default_to_personal_organisation, on: :create

  validates :title, presence: true
  validate :organisation_id_authorised_for_current_user
  validate :organisation_is_fixed, on: :update
  validate :project_matches_organisation
  validate :assignee_belongs_to_organisation
  validate :outcome_belongs_to_workflow
  validate :closed_card_cannot_move

  # Closing through the attributes API: the show page posts an outcome, or a blank one to reopen,
  # and the timestamp and actor follow from it. `close!`/`reopen!` are the direct equivalents.
  #
  # Runs on save rather than on assignment so `closed_card_cannot_move` still sees the card as it
  # was — otherwise closing a card would trip the guard that stops a closed card moving.
  before_save :sync_closure_stamp, if: :outcome_id_changed?

  # Before Stateful's after_save, which would otherwise try to apply a state given at creation as a
  # move from nowhere. See `enter_workflow`.
  after_create :enter_workflow
  after_save :keep_on_a_project_workflow

  scope :in_board_order, -> { order(board_position: :asc, created_at: :desc, id: :desc) }

  # Serialize board reorders per status. Resolve the anchor against the full destination column,
  # including cards beyond the board's display limit, and commit status and order together.
  def move_on_board(state:, before_id: nil, after_id: nil)
    if before_id.present? && after_id.present?
      errors.add(:base, 'Choose one destination anchor')
      return false
    end

    destination = project_id && workflow.statuses.active.find_by(id: state)
    if destination.nil?
      errors.add(:base, 'Card is no longer on this board')
      return false
    end

    # Ordinary state changes lock the card before inserting a transition, so the status is locked
    # first and the card second, the same order every board move takes. NO KEY UPDATE serializes
    # board reorders into one column without blocking anything that merely references the status.
    destination.with_lock('FOR NO KEY UPDATE') do
      with_lock do
        if destination.workflow_id != workflow.id || closed?
          errors.add(:base, 'Card is no longer on this board')
          return false
        end

        siblings = self.class.where(project_id:, organisation_id:, closed_at: nil)
                       .at_status(destination).where.not(id:).in_board_order.to_a
        index = if before_id.present?
                  siblings.index { it.id == before_id }
                elsif after_id.present?
                  siblings.index { it.id == after_id }&.+(1)
                else
                  siblings.size
                end
        if index.nil?
          errors.add(:base, 'The target card has moved; try again')
          return false
        end

        siblings.insert(index, self)
        update!(state: destination.id, board_position: index + 1, updated_at: Time.current)
        siblings.each_with_index do |card, offset|
          next if card.id == id || card.board_position == offset + 1

          # The moving card's commit broadcasts the new board after the whole transaction.
          card.update_columns(board_position: offset + 1) # rubocop:disable Rails/SkipsModelValidations
        end
      end
    end
    true
  rescue ActiveRecord::RecordInvalid, ModelConcerns::Stateful::InvalidTransition
    errors.add(:base, 'Card could not be moved') if errors.empty?
    false
  end

  def to_s = title

  # ── Position ────────────────────────────────────────────────────────────────────────────────

  # The status this card is in: its position. Memoised against the id it was read for, so a move
  # (which changes `current_state`) is never answered with the status it left.
  def status
    id = current_state
    return if id.nil?
    return @status if @status&.id == id

    @status = Status.find_by(id:)
  end

  # The workflow this card is on, implied by its status. A card that has not been placed yet is on
  # the workflow it would start on.
  def workflow = status&.workflow || starting_workflow

  # The workflow a new card starts on: its project's default, or its organisation's when it has
  # no project.
  def starting_workflow = project&.default_workflow || organisation&.default_workflow

  # Where a card stands before its first transition. Only a new record asks: every card records
  # its starting status when it is created.
  def initial_state = starting_workflow&.entry_status&.id

  # Free movement: every live status of the card's workflow reaches every other, and itself. The
  # current status is a key even when archived, so a card left in one can still leave it. A status
  # of any other workflow is not a key at all, so Stateful refuses it.
  def resolved_state_graph
    ids = workflow ? workflow.statuses.active.pluck(:id) : []
    [*ids, current_state].compact.uniq.index_with(:any)
  end

  # How the status reads, "Build · Doing" or just "Done". Reads the aliases a relation selected
  # with `with_current_status`, exactly as `current_state` does, so a list that adds the scope pays
  # one query and one that forgets pays N and stays correct.
  def status_label
    if has_attribute?(STATUS_ALIASES[:name])
      return Status.label_for(name: self[STATUS_ALIASES[:name]],
                              stage_name: self[STATUS_ALIASES[:stage_name]])
    end

    status&.label
  end

  # The status's category. Aliased like `status_label`.
  def status_category
    if has_attribute?(STATUS_ALIASES[:category])
      value = self[STATUS_ALIASES[:category]]
      return value && Status.categories.key(value)
    end

    status&.category
  end

  # The status's own colour, which its badges wear. Aliased like `status_label`.
  def status_colour
    return self[STATUS_ALIASES[:colour]] if has_attribute?(STATUS_ALIASES[:colour])

    status&.colour
  end

  def closed? = closed_at.present?

  # The status "Advance" moves to: the next one in board order that is not Triage or Waiting. nil
  # when there is none, or the card is closed, and the affordance is hidden.
  def advance_status
    return if closed? || status.nil?

    ordered = board_statuses
    index = ordered.index(status)
    return if index.nil?

    ordered.drop(index + 1).find { !it.triage? && !it.waiting? }
  end

  # The Waiting status "Pause" moves an In progress card to: the first in board order.
  def pause_status
    return if closed? || !status&.in_progress?

    board_statuses.find(&:waiting?)
  end

  # The In progress status a Waiting card was paused from, which "Resume" returns it to. nil when
  # it did not come from one, or that status has since been archived.
  def resume_status
    return if closed? || !status&.waiting?

    previous = transitions.where(most_recent: nil).reorder(sort_key: :desc).first&.status
    previous if previous&.in_progress? && !previous.archived?
  end

  # In a final status and not closed (ADR 0004): the card page offers to close it. An offer, never
  # an automatic close — the outcome is the closer's to give, unless the status itself closes the
  # cards that arrive in it (see `transition_to!`).
  def finished_workflow? = !closed? && status&.final? == true

  # A move a person makes, through any path: the board's `move_on_board`, the `state=` attribute
  # and a command calling this directly all arrive here. A status that closes the cards arriving in
  # it does so now, with its outcome, in the same transaction as the move.
  #
  # System moves (`record_transition!`: a deleted status draining, a project change) never close a
  # card — nobody chose to put it there.
  def transition_to!(...)
    transaction do
      super.tap { close_on_arrival }
    end
  end

  # ── Closure ─────────────────────────────────────────────────────────────────────────────────

  def close!(outcome:, by: Current.user)
    update!(closed_at: Time.current, outcome:, closed_by: by)
  end

  def reopen! = update!(closed_at: nil, outcome: nil, closed_by: nil)

  private

    def close_on_arrival
      return if closed?

      outcome = status&.closes_with_outcome
      return if outcome.nil? || outcome.archived_at

      update!(outcome:, closed_at: Time.current, closed_by: Current.user)
    end

    def default_to_personal_organisation
      self.organisation ||= creator&.personal_organisation
    end

    # Captures the signed-in user's id on transitions made through the attributes API so the audit
    # trail can answer "who moved this card?". Falls back to nil for jobs/console flows where no
    # session is active — the concern persists whatever this returns without inspecting it.
    def transition_metadata = { actor_id: Current.user&.id }

    def sync_closure_stamp
      if outcome_id.present?
        self.closed_at ||= Time.current
        self.closed_by ||= Current.user
      else
        self.closed_at = nil
        self.closed_by = nil
      end
    end

    # The board's ordering of the card's workflow, which Advance and Pause walk.
    def board_statuses = workflow.statuses.active.in_board_order.includes(:stage).to_a

    # An outcome is one of the card's own workflow's, checked only when it changes: a closed card
    # that later moves to another workflow keeps the outcome it was closed with.
    def outcome_belongs_to_workflow
      return if outcome.nil? || !outcome_id_changed?
      return if outcome.workflow_id == workflow&.id && outcome.archived_at.nil?

      errors.add(:outcome, :not_in_workflow)
    end

    # A closed card holds its status. Closing itself is not a transition, so a card can always be
    # closed — it is moving a closed card that is blocked.
    def closed_card_cannot_move
      return if !closed? || closed_at_changed?
      return if @pending_state.nil? || @pending_state == current_state

      errors.add(:state, :closed)
    end

    # Records the status a new card starts in, so every card has a transition from the moment it
    # exists and its history starts where it did. A state given at creation was already checked
    # against the workflow by Stateful's validation, so it is taken here rather than left for
    # Stateful's after_save to apply as a second move.
    #
    def enter_workflow
      to_state = @pending_state || initial_state
      @pending_state = nil
      record_initial_transition!(to_state, metadata: transition_metadata)
    end

    # A card is always on one of its project's workflows (ADR 0004). Moving it to a project that
    # does not use its workflow puts it on the project's default, in the first status of the same
    # category, or the entry status when there is none. Picking the workflow and status by hand,
    # with a preview, belongs to the card panel.
    #
    # After the save, not before: `record_transition!` locks the row, and locking refuses a record
    # with unsaved changes — the project change itself is one. Declared after Stateful's own
    # after_save, so an explicit move in the same update is applied first and then corrected.
    #
    # Through `record_transition!` because the closed guard would refuse it outright — yet a closed
    # card may not be left on a workflow its project does not use either.
    def keep_on_a_project_workflow
      return if previously_new_record? || !saved_change_to_project_id? || project.nil?
      return if project.workflows.include?(workflow)

      target = project.default_workflow
      to = target.statuses.active.in_board_order.find_by(category: status&.category) ||
           target.entry_status
      record_transition!(to.id, metadata: { actor_id: Current.user&.id, source: 'project_change' })
    end

    # Cross-tenant guard: when a card is saved on behalf of a signed-in user, the chosen
    # organisation must be one they belong to. Skipped for jobs/console/seeds where no session
    # is active (Current.user is nil), since those flows trust the caller. Read-side scoping
    # (CardsController#collection) is the matching half of this guard.
    def organisation_id_authorised_for_current_user
      return if organisation_id.blank?
      return if Current.user.nil?
      return if Current.user.organisation_ids.include?(organisation_id)

      errors.add(:organisation_id, :unauthorised)
    end

    # An organisation is chosen once, when the card is created, and is then fixed. Moving a card
    # between organisations would carry it out of the sight of everyone in the old one and into a
    # project set it was never triaged against — including moving it out of, or into, somebody's
    # personal organisation, which is the same thing wearing a different hat. What a card may still
    # do is move between the PROJECTS of its own organisation, which
    # `project_matches_organisation` bounds.
    #
    # `on: :update` because on a new record the attribute is "changed" the moment it is set.
    def organisation_is_fixed
      return if !organisation_id_changed?

      errors.add(:organisation_id, :immutable)
    end

    # A project is always scoped to a single organisation, so a card that points at a project must
    # point at that project's organisation. A card with a project and no organisation of its own
    # does not reach here as a third case — it has already been defaulted to its creator's
    # personal organisation, which the project does not belong to, so it fails as a mismatch.
    def project_matches_organisation
      return if project.blank?
      return if project.organisation_id == organisation_id

      errors.add(:project, :organisation_mismatch)
    end

    # Owning a card means being able to see it. An assignee outside the card's organisation would
    # hold a card that `visible_to` hides from them — a queue entry they cannot open. A personal
    # organisation has one member, so a personal card can only be assigned to its owner.
    def assignee_belongs_to_organisation
      return if assignee_id.blank? || organisation_id.blank?
      return if organisation.organisation_memberships.exists?(user_id: assignee_id)

      errors.add(:assignee, :not_a_member)
    end
end
