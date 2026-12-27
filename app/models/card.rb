# frozen_string_literal: true

class Card < ApplicationRecord
  self.inheritance_column = 'nuffin' # STI not used, and `type` is used for the field type.

  include ModelConcerns::Stateful
  include ModelConcerns::Syncable
  include Card::OccupancySignals

  # Bookkeeping on an already locked row is not a card edit. This narrow model neither
  # revalidates an old assignment nor runs Stateful's save callbacks.
  class Activity < ApplicationRecord
    self.table_name = 'cards'
    self.inheritance_column = nil
  end
  private_constant :Activity

  # A description is markdown, where a run of spaces is meaning: the indent of a code block, a
  # nested list, a table's alignment, including the first line's. So it loses only its leading
  # blank lines and its trailing whitespace, and a blank one is nil; everything else is stripped
  # and has its inner runs collapsed.
  strip_attributes collapse_spaces: true, except: :description
  normalizes :description, with: ->(text) { text.sub(/\A(?:[[:blank:]]*\R)+/, '').rstrip.presence }

  enum :type, { bug: 0, feature: 1, chore: 2 }, validate: true

  belongs_to :creator, class_name: 'User', inverse_of: :created_cards
  belongs_to :assignee, class_name: 'User', optional: true, inverse_of: :assigned_cards
  belongs_to :organisation
  belongs_to :project, optional: true

  # Two levels only: a parent has no parent of its own. Card::SetParent holds every rule of the
  # link. Deleting a parent detaches its children in the database.
  belongs_to :parent, class_name: 'Card', optional: true, inverse_of: :children
  has_many :children, class_name: 'Card', foreign_key: :parent_id, inverse_of: :parent,
                      dependent: nil

  # The cards that must be finished before this one, and the ones waiting for it (CardDependency).
  has_many :blocker_links, class_name: 'CardDependency', foreign_key: :blocked_id,
                           inverse_of: :blocked, dependent: nil
  has_many :blockers, through: :blocker_links
  has_many :blocked_links, class_name: 'CardDependency', foreign_key: :blocker_id,
                           inverse_of: :blocker, dependent: nil
  has_many :blocked_cards, through: :blocked_links, source: :blocked

  # Who closed it. No inverse: nobody asks a user for the cards they have closed, and declaring one
  # would put a collection on User that nothing reads.
  belongs_to :closed_by, class_name: 'User', optional: true, inverse_of: false

  # Why it was closed. Belongs to the card's workflow; nil while the card is open.
  belongs_to :outcome, optional: true

  # Its history beyond moves: every close, reopen and project change, and their undos (CardEvent).
  # Append-only, so nothing destroys a row through here; deleting the card cascades in the database.
  has_many :events, class_name: 'CardEvent', inverse_of: :card, dependent: nil

  # What people have said about it (Comment). Deleting the card cascades in the database.
  has_many :comments, inverse_of: :card, dependent: nil

  has_one :source, class_name: 'CardSource', inverse_of: :card, dependent: nil

  # Its number in the project it is in now, and in every one it has been in (CardNumber). Kept when
  # the card is deleted, by the database.
  has_one :current_number, -> { where(current: true) }, class_name: 'CardNumber',
                                                        inverse_of: false, dependent: nil

  # A card's position is one STATUS in a workflow (ADR 0004). The status id is what Stateful
  # records in `transitions.to_state`, so the history of a card is the list of statuses it moved
  # through, and the workflow it is on is the one its status belongs to.
  #
  # The graph Stateful checks is only "a live status of the card's workflow" — see
  # `resolved_state_graph`. Whether a person may make a move (restricted movement, entry rules,
  # card limits) is Workflow::Rules' to say, and every move, close, reopen and assignment the app
  # makes goes through a command that asks it: Card::Move, Card::Close, Card::Reopen and
  # Card::Assign (ADR 0003). The validations below are the last line, not the rules.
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

  # The workflow a new card starts on, when its creator picks one (ADR 0004). Read only on
  # create; afterwards a card changes workflow through Card::Relocate.
  attribute :starting_workflow_id, :string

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
  # A cable connection may retain its User across membership changes. Query current access.
  scope :visible_to, lambda { |user|
    where(organisation_id: OrganisationMembership.where(user_id: user.id).select(:organisation_id))
  }

  # Cards whose current status is this one. Every card records a transition when it is created, so
  # this is an ordinary inner join. Returns a relation that stays countable: the board reads a
  # column's total off it once the page is full.
  scope :at_status, lambda { |status|
    joins(:transitions).merge(Transition.most_recent.where(to_state: status.id))
  }

  # Cards whose current status is any of these. A subquery, so the relation stays plain enough to
  # walk with `find_each` (LockOrder.each_card).
  scope :at_any_status, lambda { |statuses|
    where(id: Transition.most_recent.where(stateable_type: 'Card', to_state: statuses.map(&:id))
                        .select(:stateable_id))
  }

  # Joins each card's current status, to group by any of its columns.
  scope :at_current_status, lambda {
    joins(:transitions).merge(Transition.most_recent)
                       .joins('JOIN statuses ON statuses.id::text = transitions.to_state')
  }

  # The cards a card limit counts this one against: its project's open cards, or, for a card with
  # no project, its organisation's other unfiled ones (ADR 0004). Card::Move judges a limit
  # against this under its locks, and Card::Actions renders the same count into the card panel.
  scope :counted_with, lambda { |card|
    where(project_id: card.project_id, organisation_id: card.organisation_id, closed_at: nil)
  }

  # Cards whose current status is in this category, whatever workflow they are on — the Triage tab.
  # A subquery rather than a join, so a list can still add `with_current_status`, which joins the
  # same two tables for its own reasons.
  scope :in_category, lambda { |category, statuses: Status.all|
    status_ids = statuses.where(category:).select(Arel.sql('statuses.id::text'))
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
  before_create { self.activity_at ||= updated_at || created_at || Time.current }
  before_update do
    if changed.intersect?(%w[title description type assignee_id project_id closed_at outcome_id])
      self.activity_at = Time.current
    end
  end

  validates :title, presence: true
  validate :organisation_id_authorised_for_current_user
  validate :organisation_is_fixed, on: :update
  validate :project_matches_organisation
  validate :assignee_belongs_to_organisation
  validate :outcome_belongs_to_workflow
  validate :closed_card_cannot_move
  validate :starting_workflow_is_available, on: :create

  # Before Stateful's after_save, which would otherwise try to apply a state given at creation as a
  # move from nowhere. See `enter_workflow`.
  after_create :enter_workflow
  # Before the saves below, which can move the card and so reload it, forgetting what changed.
  after_update :renumber, if: :saved_change_to_project_id?
  after_save :keep_on_a_project_workflow

  scope :in_board_order, -> { order(board_position: :asc, created_at: :desc, id: :desc) }
  scope :recently_active, -> { order(activity_at: :desc, id: :desc) }
  # The cards left when children are hidden: parents and cards on their own.
  scope :parentless, -> { where(parent_id: nil) }
  # Waiting for a card that is still open, whatever either one's status; and the rest.
  scope :blocked, -> { where(id: CardDependency.open.select(:blocked_id)) }
  scope :unblocked, -> { where.not(id: CardDependency.open.select(:blocked_id)) }
  # What a list's own filters add (ControllerConcerns::CardFilters).
  scope :with_filters, lambda { |children: nil, blocked: nil|
    cards = children == 'hidden' ? parentless : all
    case blocked
    when 'yes' then cards.blocked
    when 'no' then cards.unblocked
    else cards
    end
  }
  # Blocked by one that is only Done still: closing is what finishes a card.
  scope :unclosed, -> { where(closed_at: nil) }
  # For a list that shows each card's number.
  scope :with_number, -> { preload(:project, :current_number) }
  scope :in_child_order, -> { order(:child_position, :id) }

  def to_s = title

  # Such as CODA-12, or nil for a card in no project. Nil too when the card moved between the reads
  # of it and of its place, which belong to different projects then and would name another card.
  def number
    return if project.nil? || current_number&.project_id != project_id

    "#{project.code}-#{current_number.place}"
  end

  # A write to a child is also a write to its parent's page, which lists it, and after a change
  # of parent to both.
  def sync_streams(snapshot)
    parent_ids = [snapshot.before, snapshot.after].compact.pluck('parent_id').compact.uniq
    super | parent_ids.map { Sync::Streams.for_children(it) }
  end

  # Counts the open blockers of every card in a list with one query, for Card::BlockedBadge.
  def self.count_open_blockers(cards)
    cards = cards.to_a
    counts = CardDependency.open.where(blocked_id: cards.map(&:id)).group(:blocked_id).count
    cards.each { it.open_blocker_count = counts.fetch(it.id, 0) }
  end

  attr_writer :open_blocker_count

  def open_blocker_count = @open_blocker_count || blockers.unclosed.count

  # The warnings its placement carried when it was created — a card limit passed — as
  # `[key, interpolations]` under `commands.warnings`, like a command's. Empty otherwise.
  def placement_warnings = @placement_warnings || []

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

  # The workflow a new card starts on: the one its creator picked, else its project's default, or
  # its organisation's when it has no project.
  def starting_workflow
    picked = starting_workflow_id.presence && available_workflows.find_by(id: starting_workflow_id)
    picked || project&.default_workflow || organisation&.default_workflow
  end

  # The workflows this card may be on: its project's, or its organisation's live ones when it has
  # no project (ADR 0004).
  def available_workflows
    return Workflow.none if organisation.nil?

    project ? project.workflows.active : organisation.workflows.active
  end

  # Where a card stands before its first transition. Only a new record asks: every card records
  # its starting status when it is created.
  def initial_state = starting_workflow&.entry_status&.id

  # Stateful's graph: every live status of the card's workflow reaches every other, and itself —
  # restricted movement is a rule, judged by Workflow::Rules before a command writes. The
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

  # An imported outcome can be known even when the provider never reported when it closed.
  # The stored timestamp keeps those cards off open boards. Only expose a known date to readers.
  def known_closed_at = closed_at_unknown? ? nil : closed_at

  # In a final status and not closed (ADR 0004): the card page offers to close it. An offer, never
  # an automatic close — the outcome is the closer's to give, unless the status itself closes the
  # cards that arrive in it (see `transition_to!`).
  def finished_workflow? = !closed? && status&.final? == true

  # Appends a close or reopen to the card's history (CardEvent), naming the outcome it was closed
  # with by value, so a renamed outcome never rewrites the past. Called by whatever closed or
  # reopened the card, in its transaction — read before a reopen clears the outcome.
  def record_event!(action, actor_id:, **details)
    events.create!(action:, actor_id:,
                   details: { outcome_id: outcome&.id, outcome_name: outcome&.name, **details })
  end

  # One more on the card's history number (ADR 0005), which Card::Undo compares its token's
  # against: every transition — a person's or the system's — and every close, reopen or relocation
  # (CardEvent) counts one; a reorder, an edit or an assignment counts nothing. Called with the card
  # locked, so the number read back is this write's. A transition may have no other card save.
  def advance_history! = stamp_activity!(history_seq: history_seq + 1)

  # Local discussion affects collection order but not Undo. Imports bypass this path.
  def note_comment_activity! = stamp_activity!

  # A move a person makes, through any path: Card::Move, the `state=` attribute and anything else
  # calling this directly all arrive here. A status that closes the cards arriving in it does so
  # now, with its outcome, in the same transaction as the move — closed by the actor the move's
  # metadata names, else the signed-in user.
  #
  # System moves (`record_transition!`: a deleted status draining, a project change) never close a
  # card — nobody chose to put it there. A relocation into another workflow is somebody's choice,
  # and closes on arrival through `arrive!`.
  def transition_to!(to_state, metadata: {})
    transaction do
      super.tap { close_on_arrival(by_id: metadata[:actor_id] || Current.user&.id) }
    end
  end

  # A person's move into another workflow's status (Card::Relocate): written without the graph,
  # which only knows the card's current workflow — the command has already judged it on the
  # status's entry rules — but closing on arrival exactly as `transition_to!` does, because it is
  # still somebody's choice to put the card there.
  def arrive!(to_state, metadata: {})
    transaction do
      record_transition!(to_state, metadata:)
        .tap { close_on_arrival(by_id: metadata[:actor_id] || Current.user&.id) }
    end
  end

  private

    def stamp_activity!(**attributes)
      Activity.instantiate('id' => id).update!(**attributes, activity_at: Time.current)
      reload
      Sync::Buffer.add(self, operation: :update)
      Card.current_transaction.after_rollback { Sync::Buffer.discard(self) }
    end

    # Every transition a command writes takes its locks through LockOrder (ADR 0005): the status
    # the card leaves and the one it lands in, then the card — locks the command already holds are
    # taken again, which is immediate, and one it skipped raises LockOrder::OutOfOrder rather than
    # deadlocking in production. This is the one place a card's transition is written.
    #
    # Outside a command (seeds, the `state=` attribute API, `keep_on_a_project_workflow` reached
    # from a plain save) there is no ledger, and the write locks only the card, as it always has.
    #
    # Being the one place, it is also where a transition counts in the card's history number.
    def lock_for_transition!(to_state)
      if LockOrder.current.nil?
        lock! # rubocop:disable Codaset/LockOutsideLockOrder -- no ledger open: seeds and plain saves lock the card alone
      else
        LockOrder.lock!(statuses: [status, Status.find_by(id: to_state)], cards: [self])
      end
      advance_history!
      # A rolled-back transition becomes a new record again. Drop it from the association so
      # the next save on this instance cannot autosave the abandoned move.
      Card.current_transaction.after_rollback { transitions.reset }
      # Read under the lock, so it is the status this write leaves (Card::OccupancySignals).
      note_positions(project_id, current_state, to_state)
    end

    def starting_workflow_is_available
      return if starting_workflow_id.blank?
      return if available_workflows.exists?(id: starting_workflow_id)

      errors.add(:starting_workflow_id, :not_used)
    end

    def close_on_arrival(by_id:)
      return if closed?

      outcome = status&.arrival_outcome
      return if outcome.nil?

      update!(outcome:, closed_at: Time.current, closed_by_id: by_id)
      record_event!('close', actor_id: by_id, on_arrival: true)
    end

    def default_to_personal_organisation
      self.organisation ||= creator&.personal_organisation
    end

    # Captures the signed-in user's id on transitions made through the attributes API so the audit
    # trail can answer "who moved this card?". Falls back to nil for jobs/console flows where no
    # session is active — the concern persists whatever this returns without inspecting it.
    def transition_metadata = { actor_id: Current.user&.id }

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
    # That check ran before any lock, so the placement joins the one lock order (LockOrder,
    # ADR 0005) and checks again under it: the workflow shared, the project, then the status. A
    # status deleted, a workflow archived or a workflow taken off the project meanwhile holds one of
    # those until it commits, and walked its cards before this one was visible — so it is refused
    # here (`workflow_changed`), never created where no board shows it. Whichever goes second
    # waits: a removal that comes after finds the card and moves it with the rest.
    #
    # The card's own row is not locked: nobody else can see it before the commit, and `lock!`
    # reloads, which would wipe the save's bookkeeping (see `record_initial_transition!`).
    def enter_workflow
      to_state = @pending_state || initial_state
      @pending_state = nil
      LockOrder.scope do
        place!(Status.find_by(id: to_state))
        CardNumber.assign!(self)
      end
      record_initial_transition!(to_state, metadata: transition_metadata)
      note_positions(project_id, to_state)
    end

    # A card limit is judged on a move, and creating a card is not a move, so it never
    # refuses a creation; past it, blocking or not, the card is created with the warning a move
    # would carry, which the card form shows (`placement_warnings`). Counted under the status
    # lock, like a move's.
    def place!(status)
      @placement_warnings = []
      return if status.nil?

      workflow = status.workflow
      # The project afresh: locking reloads, and refuses a record with unsaved changes, which the
      # one the card was built with may have.
      LockOrder.lock!(shared: [workflow], projects: [project_id && Project.find(project_id)],
                      statuses: [status])
      if !status.archived_at.nil? || !workflow.reload.archived_at.nil? || !uses_on_create?(workflow)
        errors.add(:base, :workflow_changed)
        raise ActiveRecord::RecordInvalid, self
      end

      occupancy = Card.counted_with(self).at_status(status).where.not(id:).count
      result = Workflow::Rules.new(workflow, actor: creator).check_limit(status, occupancy:)
      # A limit that blocks a move only warns here, in the words of one that does not.
      @placement_warnings =
        result.refused? ? [[:over_limit, result.interpolations]] : result.warnings
    end

    # Read in SQL, under the project's lock: the association may be cached from before it.
    def uses_on_create?(workflow)
      return workflow.organisation_id == organisation_id if project.nil?

      ProjectWorkflow.exists?(project_id:, workflow_id: workflow.id)
    end

    def renumber = CardNumber.assign!(self)

    # A card is always on one of its project's workflows (ADR 0004). People move a card between
    # projects through Card::Relocate, which picks the workflow and status first, so this is the
    # safety net for anything else: a card left on a workflow its new project does not use goes to
    # the project's default, at Workflow#status_matching.
    #
    # After the save, not before: `record_transition!` locks the row, and locking refuses a record
    # with unsaved changes — the project change itself is one. Declared after Stateful's own
    # after_save, so an explicit move in the same update is applied first and then corrected.
    #
    # Through `record_transition!` because the closed guard would refuse it outright — yet a closed
    # card may not be left on a workflow its project does not use either.
    def keep_on_a_project_workflow
      return if previously_new_record? || !saved_change_to_project_id? || project.nil?
      return if project.uses?(workflow)

      to = project.default_workflow.status_matching(status)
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
