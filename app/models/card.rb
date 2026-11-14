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

  # A card's position is two dimensions: which PIPELINE it is in, and which LANE of that pipeline.
  # The lanes are fixed and live here; the pipelines are rows, owned by a project, so each project
  # shapes its own sequence. See Pipeline.
  #
  #   triage ──▶ todo ──▶ doing ──▶ done      Arrows are the recommended progression that
  #     ▲         ▲         │  ▲      │       "Advance" follows. Movement between these four
  #     └─────────┴─────────┴──┼──────┘       is otherwise free.
  #                            │
  #                            ▼
  #                         paused            Only from doing. Only back to doing.
  #
  #   triage ⟺ pipeline_id IS NULL     ·     nothing is terminal; closing is what finishes a card
  #
  # Card type no longer gates any of this — every pipeline in a project is open to every card in
  # it. `bug`/`feature`/`chore` are a label and a filter.
  LANES = %w[triage todo doing done paused].freeze

  # The lanes the board renders as columns. `triage` is excluded because it has its own tab, and
  # because a triage card is by definition not in the pipeline the board is showing.
  BOARD_LANES = %w[todo doing paused done].freeze

  # Every lane reaches ITSELF. That is load-bearing rather than decorative: a card moving between
  # pipelines keeps its lane, and `Stateful#transition_to!` re-checks this graph on the way in, so
  # without the self-edges every pipeline-only move would raise InvalidTransition — the exact move
  # this two-dimensional position exists to support.
  LANE_GRAPH = {
    'triage' => %w[triage todo doing done].freeze,
    'todo' => %w[triage todo doing done].freeze,
    'doing' => %w[triage todo doing done paused].freeze,
    'done' => %w[triage todo doing done].freeze,
    'paused' => %w[doing paused].freeze
  }.freeze

  # Closing is orthogonal to position: a closed card keeps its (pipeline, lane), and reopening
  # restores it exactly. That is why these are columns rather than another lane, and why a card
  # that has shipped is still movable — closure, not position, is what says "finished".
  enum :closed_reason, { duplicate: 0, unplanned: 1, complete: 2 }, prefix: :closed

  # The attributes a person edits on the card FORM. Three modules need this set and none of them
  # can derive it from the schema: the controller permits it, the form embeds a baseline of it so
  # a write can tell an edit from an untouched field, and the Lock channel allowlists it so a
  # field somebody is typing in can be marked busy. They were three separate literals, agreeing by
  # hand, with Lock's deliberately carrying `state` on top. Nothing checked them against each other,
  # and both ways of drifting fail silently: a field missing from the baseline clobbers a concurrent
  # edit, and one missing from the Lock list is edited with no marker.
  #
  # Form-rendered is the boundary, not person-edited. `state`, `pipeline_id` and `closed_reason`
  # are edited too, by the show page's own affordances rather than by this form — which is why
  # Lock names `state` on top of this set, and why the form baseline cannot (see
  # Components::Card::Resource::Form).
  #
  # ADDING A FIELD HERE MAKES IT MASS-ASSIGNABLE. One of the three readers is the controller's
  # `params.expect` allowlist, so a field added for a rendering reason is writable by any POST or
  # PATCH in the same edit, with no second review. That is the price of the set being shared, and
  # it is the reason the members that matter carry their own validations — see
  # `organisation_id_authorised_for_current_user`, `organisation_is_fixed`,
  # `project_matches_organisation` and `assignee_belongs_to_organisation` below. A new member
  # needs the same treatment before it goes in.
  EDITABLE_ATTRIBUTES = %i[title type description organisation_id project_id assignee_id].freeze

  stateful initial: 'triage', graph: LANE_GRAPH

  # The column `with_current_position` selects the current pipeline's name into.
  PIPELINE_NAME_ALIAS = 'preloaded_pipeline_name'

  # `with_current_state` folds the lane into the row; this adds the other half of the position, so
  # a list rendering "dev · doing" per row costs one query rather than two per card.
  #
  # Lives here rather than in Stateful because the pipeline is Card's second dimension, not
  # something the concern knows about. LEFT JOIN because a card in triage has no pipeline, which is
  # the normal case rather than an edge one.
  scope :with_current_position, lambda {
    with_current_state
      .joins('LEFT OUTER JOIN pipelines ON pipelines.id = transitions.pipeline_id')
      .select("pipelines.name AS #{PIPELINE_NAME_ALIAS}")
  }

  # Cards the given user may read and write: anything in an organisation they belong to. That is
  # the whole rule, because every card has an organisation — a card nobody filed anywhere belongs
  # to its creator's personal one, which they are the only member of. See Organisation.
  scope :visible_to, ->(user) { where(organisation_id: user.organisation_ids) }

  # Cards at a position. Every caller composes further — visible_to, in_board_order, includes,
  # limit — so this returns a relation rather than an array, and stays countable: the board reads
  # a column's total off it once the page is full.
  #
  # Triage is a different query SHAPE, not a different argument. A card that has never transitioned
  # has no row to match, and it is in triage; a card that has moved back to triage has a row naming
  # no pipeline. One anti-join covers both, where every other position is an inner join. Callers
  # get a relation either way and never have to know which they asked for.
  scope :at, lambda { |position|
    if position.triage?
      where.not(id: Transition.left_triage)
    else
      joins(:transitions).merge(Transition.at_position(position.pipeline_id, position.lane))
    end
  }

  # Folds the lane into the row for a relation that already joins transitions — which `at` does, on
  # every branch but triage. Chain it last: a custom SELECT cannot be counted in SQL, so `at` stays
  # plain until a caller has finished counting. `with_current_state` would do the same job and add
  # a second, LEFT, join to do it.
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
  validate :lane_and_pipeline_agree
  validate :pipeline_is_available
  validate :pause_stays_in_one_pipeline
  validate :closed_card_cannot_move

  # Closing through the attributes API: the show page posts a reason, or a blank one to reopen,
  # and the timestamp and actor follow from it. `close!`/`reopen!` are the direct equivalents.
  #
  # Runs on save rather than on assignment so `closed_card_cannot_move` still sees the card as it
  # was — otherwise closing a card would trip the guard that stops a closed card moving.
  before_save :sync_closure_stamp, if: :closed_reason_changed?
  after_save :reset_position_when_project_changes

  scope :in_board_order, -> { order(board_position: :asc, created_at: :desc, id: :desc) }

  # Serialize board reorders per pipeline. Resolve the anchor against the full destination lane,
  # including cards beyond the board's display limit, and commit lane and order together.
  def move_on_board(state:, before_id: nil, after_id: nil)
    if before_id.present? && after_id.present?
      errors.add(:base, 'Choose one destination anchor')
      return false
    end

    destination = pipeline
    if destination.nil? || project_id.nil? || BOARD_LANES.exclude?(state)
      errors.add(:base, 'Card is no longer on this board')
      return false
    end

    # Ordinary state changes lock the card before inserting a transition. Its pipeline foreign
    # key takes KEY SHARE, so FOR UPDATE here would deadlock against that card lock. NO KEY UPDATE
    # still serializes board reorders while allowing those transition inserts to finish.
    destination.with_lock('FOR NO KEY UPDATE') do
      with_lock do
        if pipeline_id != destination.id || closed?
          errors.add(:base, 'Card is no longer on this board')
          return false
        end

        siblings = self.class.where(project_id:, organisation_id:, closed_at: nil)
                       .at(Position.new(pipeline: destination, lane: state))
                       .where.not(id:).in_board_order.to_a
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
        update!(state:, board_position: index + 1, updated_at: Time.current)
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

  # The pipeline half of the position. Lives on the transition row, not on the card, for the same
  # reason the lane does — see ModelConcerns::Stateful.
  def pipeline = current_transition&.pipeline

  # `@pipeline_assigned` distinguishes "nothing was assigned" from "nil was assigned", and the
  # blank option in a picker means triage. Collapsing the two would make triage unreachable
  # through the attributes API, which is the path both Advance-from-triage and the pipeline drain
  # depend on.
  def pipeline_id = @pipeline_assigned ? @pending_pipeline_id : current_transition&.pipeline_id

  # Queues a pipeline move. Also queues the lane, because Stateful keys its pending machinery off
  # `@pending_state` — without this a pipeline-only change would never reach the after_save.
  #
  # Only when nobody named a lane, so a `state=` in the same assignment wins whichever order the
  # two arrive in. Keeping the lane unchanged is what `Card::LANE_GRAPH`'s self-edges exist to
  # permit.
  #
  # Written as an `if` rather than `@pending_state ||=` on purpose. The cop
  # `Naming/MemoizedInstanceVariableName` reads `||=` in a setter as memoization and autocorrects
  # it to `@pipeline_id` — an ivar nothing reads, which silently turns every pipeline-only move
  # into a no-op. That is not hypothetical; it is where this line had got to.
  def pipeline_id=(value)
    @pipeline_assigned = true
    @pending_pipeline_id = value.presence
    @pending_state = current_state if @pending_state.nil?
  end

  # Pipelines this card may enter: its project's, or the system set when it has no project.
  #
  # `defined?` rather than comparing to nil. For a card with no project both the memo key and
  # `project_id` are nil on the first call, so an `==` guard would report a hit and hand back the
  # uninitialised ivar — and every caller doing `.first` would get NoMethodError on nil.
  def available_pipelines
    return @available_pipelines if defined?(@available_pipelines_key) &&
                                   @available_pipelines_key == project_id

    @available_pipelines_key = project_id
    @available_pipelines = Pipeline.active.for_project(project_id).in_order.to_a
  end

  # Reads the alias a relation selected for it, exactly as `current_state` does, so a list that
  # adds `with_current_position` pays one query and one that forgets pays N and stays correct.
  def current_pipeline_name
    return self[PIPELINE_NAME_ALIAS] if has_attribute?(PIPELINE_NAME_ALIAS)

    pipeline&.name
  end

  # Where this card sits, as one value. Loads the pipeline, so it costs a query on a card that was
  # not loaded with one — fine for a card page, which is where it is wanted. A list wants
  # `position_label` instead: it renders the same thing off the alias without a query per row.
  #
  # Raises Position::Incoherent on a row naming a lane but no pipeline, which the FK on
  # `transitions.pipeline_id` nullifies into existence if a pipeline is destroyed out from under a
  # card. Nothing does that: pipelines archive rather than destroy, and the one cascade that
  # reaches them — Project#destroy — drains every card to triage first. The raise is the assumption
  # stated out loud, not a case to defend against.
  def position
    return Position.triage if current_state == Position::TRIAGE

    Position.new(pipeline:, lane: current_state)
  end

  # How a position reads: "dev · doing", or just "triage" when there is no pipeline. Formatted by
  # Position so there is one definition of it, but fed the alias rather than a built Position —
  # see Card::Position.label for why that split exists.
  def position_label
    Position.label(pipeline_name: current_pipeline_name, lane: current_state)
  end

  def closed? = closed_at.present?
  def pausable? = current_state == 'doing' && !closed?

  # The Position along the recommended progression — what "Advance" moves to. nil when there is no
  # sensible next step, and the affordance is hidden: a closed card, or a project whose pipelines
  # have all been archived and so has nowhere to send a triage card.
  #
  # Never triage: advancing moves a card into work, never out of it. So every branch here pairs a
  # pipeline with a lane, and Position's constructor holds that.
  def recommended_next_position
    return if closed?

    case current_state
    when 'triage' then available_pipelines.first&.then { Position.new(pipeline: it, lane: 'todo') }
    when 'paused', 'todo' then Position.new(pipeline:, lane: 'doing')
    when 'doing' then Position.new(pipeline:, lane: 'done')
    when 'done' then next_pipeline&.then { Position.new(pipeline: it, lane: 'todo') }
    end
  end

  # Done in the project's last active pipeline: nowhere left to advance, so the card page offers to
  # close it as complete. An offer, never an automatic close — the reason is the closer's to give,
  # and a closed card cannot be moved, so a premature Advance would otherwise lock it.
  #
  # Compared against the last available pipeline rather than inferred from `next_pipeline` being
  # nil, which is also nil for a card left in an archived pipeline that is not the end of anything.
  def finished_workflow?
    return false if closed? || current_state != 'done'

    last = available_pipelines.last
    !last.nil? && last.id == pipeline&.id
  end

  # The pipeline after this card's current one, by position. nil at the end of the sequence.
  def next_pipeline
    return if pipeline.nil?

    index = available_pipelines.index { it.id == pipeline.id }
    available_pipelines[index + 1] if index
  end

  # ── Closure ─────────────────────────────────────────────────────────────────────────────────

  def close!(reason:, by: Current.user)
    update!(closed_at: Time.current, closed_reason: reason, closed_by: by)
  end

  def reopen! = update!(closed_at: nil, closed_reason: nil, closed_by: nil)

  private

    def default_to_personal_organisation
      self.organisation ||= creator&.personal_organisation
    end

    # Captures the signed-in user's id on transitions made through the attributes API so the audit
    # trail can answer "who moved this card?". Falls back to nil for jobs/console flows where no
    # session is active — the concern persists whatever this returns without inspecting it.
    def transition_metadata = { actor_id: Current.user&.id }

    def sync_closure_stamp
      if closed_reason.present?
        self.closed_at ||= Time.current
        self.closed_by ||= Current.user
      else
        self.closed_at = nil
        self.closed_by = nil
      end
    end

    # The pipeline half of this card's position, handed to Stateful so it lands on the transition
    # row alongside the lane. A change to it counts as a move even when the lane is unchanged.
    def transition_attributes = { pipeline_id: }

    # Cleared once per save by Stateful, so a second save does not replay the move.
    def clear_pending_transition_state = @pipeline_assigned = false

    # The same rule Position's constructor enforces, asked here so a form post gets a 422 with a
    # locale key rather than the raise an internal caller would deserve. One rule, two readings —
    # which is why this asks Position rather than restating it.
    def lane_and_pipeline_agree
      return if Position.coherent?(pipeline_id:, lane: state)

      in_triage = state == Position::TRIAGE
      errors.add(:state, in_triage ? :triage_requires_no_pipeline : :lane_requires_pipeline)
    end

    # Only when the pipeline is actually changing. A card parked in an archived pipeline must still
    # be able to change lane — the rule is that no card may move *into* an archived pipeline, not
    # that a card already there is frozen.
    def pipeline_is_available
      return if pipeline_id.blank?
      return if pipeline_id == current_transition&.pipeline_id
      return if available_pipelines.any? { it.id == pipeline_id }

      errors.add(:pipeline_id, :unavailable)
    end

    # Pausing is a within-pipeline move: you pause the work you are doing, you do not pause into
    # somewhere else.
    def pause_stays_in_one_pipeline
      return if state != 'paused'
      return if pipeline_id == current_transition&.pipeline_id

      errors.add(:state, :pause_changes_pipeline)
    end

    # A closed card holds its position so reopening can restore it. Closing itself is not a
    # transition, so a card can always be closed — it is moving a closed card that is blocked.
    def closed_card_cannot_move
      return if !closed? || closed_at_changed?
      return if @pending_state.nil? && !@pipeline_assigned

      errors.add(:state, :closed)
    end

    # Reassigning a project strands a card in a pipeline the new project does not own.
    #
    # After the save, not before: `record_transition!` locks the row, and locking refuses a record
    # with unsaved changes — the project change itself is one. Declared after Stateful's own
    # after_save, so an explicit move in the same update is applied first and then corrected.
    #
    # Through `record_transition!` rather than the attributes API because the graph would refuse it
    # (a paused card cannot reach triage) and the closed guard would refuse it outright — yet
    # neither may be left pointing at a pipeline their project does not own.
    def reset_position_when_project_changes
      return if !saved_change_to_project_id?

      pipeline_id = current_transition&.pipeline_id
      return if pipeline_id.nil?
      return if available_pipelines.any? { it.id == pipeline_id }

      metadata = { actor_id: Current.user&.id, source: 'project_change' }
      record_transition!('triage', pipeline_id: nil, metadata:)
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
