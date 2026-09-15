# frozen_string_literal: true

# Adds an event-sourced state machine to a model.
#
# State is not stored on the model itself — every transition is recorded as a row in the
# polymorphic `transitions` table, and the latest one (flagged `most_recent: true`) defines the
# model's `current_state`. This means the full audit trail of every state change is preserved with
# timestamps and metadata, and `current_state` is always derived from history rather than mutated
# in place.
#
# The state graph is declared up front and frozen, so allowed transitions are part of the class
# definition (not data) and can't be mutated at runtime.
#
# Example:
#
#   class Invoice < ApplicationRecord
#     include ModelConcerns::Stateful
#
#     stateful initial: 'pending',
#              graph: {
#                'pending'    => %w[submitted cancelled],
#                'submitted'  => %w[paid failed],
#                'draft'      => :any,        # wildcard — see below
#                'paid'       => [],          # terminal
#                'failed'     => [],          # terminal
#                'cancelled'  => []           # terminal
#              }
#   end
#
#   invoice.current_state          # => "pending"
#   invoice.transition_to!('submitted', metadata: { actor_id: user.id, source: 'web' })
#   invoice.can_transition_to?('paid')
#
# State also behaves as a regular attribute. Assigning `state=` queues a transition that fires in
# an `after_save` callback, so the standard `assign_attributes` / `update` API works:
#
#   invoice.state = 'submitted'
#   invoice.save                                  # records the transition iff the row saves
#   invoice.update(state: 'paid', amount: 99_00)  # combined attribute + state change in one call
#
# Validation rejects unreachable targets before save, so `valid?` and the `errors` hash work as
# expected and the host model never half-persists. To attach audit metadata to transitions made
# via the attributes API, override the private `transition_metadata` method on the host model.
#
# A graph value of `:any` permits transitions to any other state declared as a key in the graph.
# Unknown target states still raise `InvalidTransition`, so typos cannot slip through. A value of
# `[]` makes the state terminal.
#
# ## Metadata
#
# Each transition row carries a `metadata` jsonb column (defaults to `{}`) that is opaque to the
# concern — it is never read or validated here. Use it to capture *why* a transition happened, so
# the audit trail is more than a list of state names. Typical contents:
#
#   * `actor_id` / `actor_type` — who triggered the change
#   * `source`                  — `"web"`, `"api"`, `"job:cleanup"`, etc.
#   * `reason`                  — human-readable explanation, error message
#   * correlation IDs           — request_id, job_id for cross-system tracing
#
# Because the column is jsonb, anything JSON-serializable works. Treat it as write-once history:
# don't mutate metadata after a transition is recorded — add another transition (even to the same
# target state) instead.
module ModelConcerns::Stateful
  extend ActiveSupport::Concern

  # Raised when `transition_to!` is called with a target not allowed by the graph for the current
  # state. The graph itself is the source of truth — this error reflects a programming error, not
  # a recoverable runtime condition.
  class InvalidTransition < StandardError; end

  # The column `with_current_state` selects the most-recent state into. Named rather than inlined
  # because the scope that writes it and the reader that finds it have to agree, and they live at
  # opposite ends of this file.
  CURRENT_STATE_ALIAS = 'preloaded_current_state'

  class_methods do
    # Declare the state machine for this model.
    #
    # @param initial [String] the state assumed before any transition exists
    # @param graph   [Hash{String => Array<String>, :any}] adjacency map of from_state => permitted
    #   targets. Use `:any` for a wildcard, `[]` for a terminal state. Frozen at declaration time.
    def stateful(initial:, graph:)
      class_attribute :state_graph,   instance_writer: false, default: graph.freeze
      class_attribute :initial_state, instance_writer: false, default: initial

      has_many :transitions, -> { order(sort_key: :asc) }, # rubocop:disable Rails/InverseOf
               as: :stateable, dependent: :destroy

      # Folds the current state into the row, so a list of N records costs one query instead of
      # N+1 — `current_state` otherwise fires `find_by(most_recent: true)` per record.
      #
      # The join has to be LEFT, and the condition cannot move into `where(transitions: ...)`:
      # superseded transitions are marked `most_recent: NULL`, not `false` (see
      # `apply_pending_state_change`), so matching `[true, nil]` would match *every* transition and
      # return one row per historic state. `most_recent IS TRUE` keeps the one current row, and
      # `transitions.id IS NULL` keeps records that have never transitioned at all — which is
      # exactly the case `initial_state` exists for, and the one an inner join would silently drop.
      #
      # Do not chain `.count` onto it. A relation carrying a custom SELECT cannot be counted in
      # SQL — ordinary Rails, not this scope — so count the unscoped relation instead.
      scope :with_current_state, lambda {
        left_joins(:transitions)
          .where('transitions.most_recent IS TRUE OR transitions.id IS NULL')
          .select("#{table_name}.*, transitions.to_state AS #{CURRENT_STATE_ALIAS}")
      }

      validate :pending_state_must_be_reachable
      after_save :apply_pending_state_change
    end
  end

  # The latest transition row, or nil if the model has never transitioned.
  def current_transition = transitions.find_by(most_recent: true)

  # Derives the current state from the transition history, falling back to `initial_state` when no
  # transitions exist yet. Never reads from a stored state column — but it will read an alias a
  # relation selected for it.
  #
  # The preloaded branch is what makes `with_current_state` work without any caller knowing. A list
  # that adds the scope pays one query; one that forgets pays N and stays correct, so the
  # optimisation can be added or dropped anywhere without a second code path to keep in step.
  #
  # It is a cache, and the only thing that invalidates it is the `lock!` in `transition_to!`:
  # `reload` re-runs the query without the custom SELECT, the attribute stops existing, and this
  # goes back to asking. Keep that. Without it, a preloaded record would carry on reporting the
  # state it was loaded with after its own write — silently, and only on the write path.
  def current_state
    if has_attribute?(CURRENT_STATE_ALIAS)
      return self[CURRENT_STATE_ALIAS] || self.class.initial_state
    end

    current_transition&.to_state || self.class.initial_state
  end

  # The state graph applicable to *this* record. Defaults to the class-level graph; host models
  # with per-record graphs (e.g. one graph per `type`) override this to resolve the right one. The
  # concern reads transitions exclusively through here, so an override scopes every check —
  # `can_transition_to?`, `transition_to!`, and the reachability validation — to the resolved graph.
  def resolved_state_graph = self.class.state_graph

  # Whether `to_state` is reachable from the current state per the graph. Returns false for unknown
  # target states even when the current state has the `:any` wildcard — wildcards still require the
  # target to be a known state.
  def can_transition_to?(to_state)
    permitted = resolved_state_graph.fetch(current_state, [])
    permitted == :any ? resolved_state_graph.key?(to_state) : permitted.include?(to_state)
  end

  # Records a transition to `to_state` and returns the new transition row.
  #
  # Wrapped in a transaction with a row lock to prevent two concurrent callers from each appending
  # a `most_recent: true` row (the lock serializes the read-current-state / clear-most-recent /
  # insert sequence). `sort_key` is monotonically increasing so the history can be replayed
  # deterministically even when timestamps collide.
  #
  # @param to_state [String] target state, must be reachable per the graph
  # @param metadata [Hash] arbitrary context for the audit trail (actor, source, reason,
  #   correlation IDs). Persisted as jsonb on the transition row; opaque to this concern. See
  #   module-level docs for conventions.
  # @param attributes [Hash] extra columns to write on the transition row. Hosts whose state has
  #   more than one dimension pass the other dimensions here — see `transition_attributes`.
  # @raise [InvalidTransition] if the target is not permitted by the graph
  def transition_to!(to_state, metadata: {}, **attributes)
    write_transition!(to_state, metadata:, enforce_graph: true, **attributes)
  end

  # Records a transition WITHOUT consulting the graph. Same lock, same `sort_key` sequencing, same
  # exactly-one-most_recent guarantee — only the reachability check is skipped.
  #
  # For system actions that must succeed regardless of what the graph permits: draining a deleted
  # pipeline, resetting a card whose project changed. Both move cards the graph would refuse (a
  # paused card cannot reach triage) on behalf of a decision the user already made elsewhere.
  #
  # Never call it from a user-initiated move. The graph is what stops a user putting a record
  # somewhere incoherent, and this is the door around it.
  def record_transition!(to_state, metadata: {}, **attributes)
    write_transition!(to_state, metadata:, enforce_graph: false, **attributes)
  end

  # Reloading discards unsaved changes, and a queued state change is one of them.
  #
  # Without this a pending state outlives a rejected save and is applied by the *next* successful
  # save on the same instance — a validation failure turning into a move nobody asked for, one
  # write later. `lock!` reloads too, which is why the clear has to be idempotent.
  def reload(...)
    @pending_state = nil
    clear_pending_transition_state
    super
  end

  # Elapsed time since entering the current state, or nil before any transition.
  def time_in_current_state
    Time.current - current_transition.created_at if current_transition
  end

  # Timestamp of the *first* time `state` was entered, or nil if never entered. Useful when a state
  # can be entered more than once and you want the original.
  def entered_state_at(state) = transitions.where(to_state: state).minimum(:created_at)

  # The pending state assigned via `state=` if any, otherwise the persisted `current_state`. Lets
  # form helpers and other ActiveModel-aware code treat this like a regular attribute.
  def state = @pending_state || current_state

  # Queues a state change. Persists when the record is saved — `apply_pending_state_change` fires
  # in `after_save` and records the transition. Validation prevents the save when the target is
  # not reachable from the current state. Blank values clear the pending change.
  def state=(value)
    @pending_state = value.presence
  end

  private

    # The one writer both public entry points share, so the lock, the `most_recent` bookkeeping and
    # the `sort_key` sequencing cannot drift apart between the checked and unchecked paths.
    #
    # `lock!` reloads, which drops the CURRENT_STATE_ALIAS attribute if a relation selected one —
    # see `current_state`. That is what stops a preloaded record answering the graph check two
    # lines below with the state it was loaded with rather than the one it is in.
    def write_transition!(to_state, metadata:, enforce_graph:, **attributes)
      self.class.transaction do
        lock!

        reject_unreachable!(to_state) if enforce_graph

        transitions.where(most_recent: true).update_all(most_recent: nil) # rubocop:disable Rails/SkipsModelValidations

        transitions.create!(
          to_state:,
          most_recent: true,
          sort_key: (transitions.maximum(:sort_key) || 0) + 1,
          metadata:,
          **attributes
        )
      end
    end

    def reject_unreachable!(to_state)
      from_state = current_state
      graph      = resolved_state_graph
      permitted  = graph.fetch(from_state, [])
      rejected   = permitted == :any ? !graph.key?(to_state) : permitted.exclude?(to_state)
      return if !rejected

      raise InvalidTransition,
            "Cannot transition #{self.class.name}##{id} from #{from_state} to #{to_state}"
    end

    # Extra columns written on every transition row that form part of the record's position.
    # Override on hosts whose state has more than one dimension.
    #
    # Keys must be columns on the transitions table. The values are compared against the current
    # row to decide whether a queued change is a real move, so a change to any of them counts as a
    # transition even when `to_state` is unchanged — which is the point: a card moving between
    # pipelines without changing lane is still a move.
    def transition_attributes = {}

    # Called once per save, after the pending state is consumed — whether or not a transition was
    # written, and whether or not the save raised. Override on hosts that need to clear the
    # bookkeeping their `transition_attributes` reads from.
    #
    # It exists so a host never has to override `apply_pending_state_change`, which is this
    # concern's `after_save` body and carries no contract about its name or its timing.
    def clear_pending_transition_state = nil

    # Hook for host models to attach audit context (actor, source, reason, correlation IDs) to
    # transitions performed via the attributes API. Defaults to an empty hash so the concern stays
    # decoupled from web/job context. Override on the host model when you have a Current-style
    # source of actor info.
    def transition_metadata = {}

    def pending_state_must_be_reachable
      return if @pending_state.nil? || @pending_state == current_state
      return if can_transition_to?(@pending_state)

      errors.add(:state, :unreachable, from: current_state, to: @pending_state)
    end

    def apply_pending_state_change
      pending = @pending_state
      @pending_state = nil
      return if pending.nil?

      attributes = transition_attributes
      return if pending == current_state && transition_attributes_unchanged?(attributes)

      transition_to!(pending, metadata: transition_metadata, **attributes)
    ensure
      clear_pending_transition_state
    end

    # A queued change is a no-op only when BOTH dimensions match what is already recorded. Without
    # the attribute half, a host that changes only a secondary dimension — a card moving pipeline
    # while staying in the same lane — would be dropped here as "no change", silently.
    def transition_attributes_unchanged?(attributes)
      current = current_transition
      attributes.all? { |name, value| current&.public_send(name) == value }
    end
end
