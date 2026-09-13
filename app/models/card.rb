# frozen_string_literal: true

class Card < ApplicationRecord
  self.inheritance_column = 'nuffin' # STI not used, and `type` is used for the field type.

  include ModelConcerns::Stateful
  include ModelConcerns::Syncable

  strip_attributes collapse_spaces: true

  enum :type, { bug: 0, feature: 1, chore: 2 }, validate: true

  belongs_to :creator, class_name: 'User', inverse_of: :created_cards
  belongs_to :assignee, class_name: 'User', optional: true, inverse_of: :assigned_cards
  belongs_to :organisation, optional: true
  belongs_to :project, optional: true

  # Per-type workflows. Each card type has its own recommended pipeline and its own set of states.
  # Movement is free *within* a type — every state maps to :any, which the Stateful concern scopes
  # to this graph's own keys, so e.g. a bug can never reach plan:*. The pipeline order below is the
  # recommended progression surfaced by the "Advance" affordance, not a hard constraint.
  #
  #   bug:            triage → dev:* → qa:* → deploy:staging:* → deploy:production:*
  #   feature/chore:  triage → plan:* → dev:* → qa:* → deploy:staging:* → deploy:production:*
  #
  #   *:doing ⇄ *:paused (plan/dev only)   ·   closed:* reachable from anywhere (reopenable)
  #   deploy:production:done is the one terminal state.
  PIPELINES = {
    'bug' => %w[
      triage
      dev:todo dev:doing dev:done
      qa:todo qa:doing qa:done
      deploy:staging:todo deploy:staging:doing deploy:staging:done
      deploy:production:todo deploy:production:doing deploy:production:done
    ].freeze,
    'feature' => %w[
      triage
      plan:todo plan:doing plan:done
      dev:todo dev:doing dev:done
      qa:todo qa:doing qa:done
      deploy:staging:todo deploy:staging:doing deploy:staging:done
      deploy:production:todo deploy:production:doing deploy:production:done
    ].freeze
  }.tap { it['chore'] = it['feature'] }.freeze

  # Paused lanes per type (off each phase's :doing), and where resuming returns to.
  PAUSED_BY_TYPE = {
    'bug' => %w[dev:paused].freeze,
    'feature' => %w[plan:paused dev:paused].freeze,
    'chore' => %w[plan:paused dev:paused].freeze
  }.freeze
  PAUSED_RESUMES_TO = { 'plan:paused' => 'plan:doing', 'dev:paused' => 'dev:doing' }.freeze

  # Inverse of PAUSED_RESUMES_TO: the paused lane a working (:doing) state can pause into.
  PAUSE_TARGETS = PAUSED_RESUMES_TO.invert.freeze

  # Closeable from any state and (per product decision) reopenable, so they map to :any too.
  CLOSED_STATES = %w[closed:duplicate closed:unplanned closed:complete].freeze

  # The single terminal state: once shipped to production, the card is done.
  TERMINAL_STATE = 'deploy:production:done'

  # Per-type adjacency map: every state → :any (free movement, scoped to the type's own keys),
  # except the terminal end. Inner hashes are frozen too — the concern's graph.freeze is shallow.
  STATE_GRAPH = PIPELINES.to_h do |type, pipeline|
    states = pipeline + PAUSED_BY_TYPE.fetch(type) + CLOSED_STATES
    [type, states.index_with { :any }.merge(TERMINAL_STATE => [].freeze).freeze]
  end
  STATE_GRAPH.freeze

  stateful initial: 'triage', graph: STATE_GRAPH

  # Cards the given user may read and write: anything in an organisation they belong to, plus
  # orphans (no organisation) they created or are assigned to. A NULL organisation_id matches no
  # membership, so orphans need the explicit clauses — without them a card would vanish the moment
  # its organisation was removed, while still being listed by the dashboard's assigned/created
  # tabs, which are scoped by user rather than by org.
  scope :visible_to, lambda { |user|
    where(organisation_id: user.organisation_ids)
      .or(where(organisation_id: nil, creator_id: user.id))
      .or(where(organisation_id: nil, assignee_id: user.id))
  }

  validates :title, presence: true
  validate :organisation_id_authorised_for_current_user
  validate :project_matches_organisation
  validate :type_supports_state

  def to_s = title

  # The workflow graph for this card's type, resolving the Stateful concern's per-record hook.
  # Falls back to an empty graph for a typeless in-memory card, so it permits no transitions
  # rather than raising on a missing key.
  def resolved_state_graph = STATE_GRAPH.fetch(type, {})

  # The next state along this card's recommended pipeline — what the "Advance" affordance moves to.
  # A paused card resumes to its phase's :doing lane; a closed, terminal, or typeless card has no
  # recommended next step (returns nil), and the affordance is hidden.
  def recommended_next_state
    return if type.blank?

    state = current_state
    return PAUSED_RESUMES_TO[state] if PAUSED_RESUMES_TO.key?(state)
    return if CLOSED_STATES.include?(state)

    pipeline = PIPELINES.fetch(type)
    index = pipeline.index(state)
    pipeline[index + 1] if index
  end

  # The paused lane for this card's current phase when it's actively in progress (the :doing lane
  # of a phase that supports pausing — plan or dev). nil when pausing doesn't apply. Drives the
  # optional "Pause" affordance.
  def pausable_state = PAUSE_TARGETS[current_state]

  private

    # Captures the signed-in user's id on transitions made through the attributes API so the audit
    # trail can answer "who moved this card?". Falls back to nil for jobs/console flows where no
    # session is active — the concern persists whatever this returns without inspecting it.
    def transition_metadata = { actor_id: Current.user&.id }

    # Each type has its own graph, so changing type can strand a card in a state its new workflow
    # does not contain — a feature in `plan:doing` becoming a bug, whose pipeline has no planning
    # phase at all. Nothing raises; the card simply becomes immovable, because every transition is
    # looked up from a `current_state` the graph does not know and finds an empty permitted set.
    #
    # Checked against `state` (the pending value if one was assigned, else the persisted one) and
    # only while the type is actually changing, so an already-stranded row stays saveable rather
    # than being locked out of every future edit.
    #
    # Changing type and state together does not get around it: `pending_state_must_be_reachable`
    # evaluates the move from `current_state` in the *new* graph, which does not contain it. That
    # is the honest answer — there is no correct destination for a `plan:doing` bug, so the card
    # has to be moved into a state both workflows share before its type can change.
    def type_supports_state
      return if type.blank?
      return if !will_save_change_to_type?
      return if resolved_state_graph.key?(state)

      errors.add(:type, :unsupported_state, state:)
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

    # A project is always scoped to a single organisation, so a card that points at a project must
    # also point at that project's organisation. We enforce both halves: pick a project without an
    # org, or pick a project from a different org, and the card refuses to save.
    def project_matches_organisation
      return if project.blank?

      if organisation_id.blank?
        errors.add(:project, :requires_organisation)
      elsif project.organisation_id != organisation_id
        errors.add(:project, :organisation_mismatch)
      end
    end
end
