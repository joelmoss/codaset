# frozen_string_literal: true

require 'test_helper'

class StatefulTest < ActiveSupport::TestCase
  with_model :StatefulRecord do
    table id: :uuid, default: -> { 'uuidv7()' } do |t|
      t.string :title
      t.timestamps
    end

    model do
      include ModelConcerns::Stateful

      stateful initial: 'pending',
               graph: {
                 'pending' => %w[pending_submission failed],
                 'pending_submission' => %w[submitted failed],
                 'submitted' => %w[paid_out failed],
                 'paid_out' => [],
                 'failed' => []
               }
    end
  end

  # Memoised rather than built in a `setup` block: since with_model 2.3.0 the minitest lifecycle
  # runs the framework's setup callbacks *before* it defines the model constant, so a `setup` block
  # referencing `StatefulRecord` raises NameError.
  def record = @record ||= StatefulRecord.create!(title: 'Test record')

  test 'current_state returns initial_state when no transitions exist' do
    assert_equal('pending', record.current_state)
    assert_nil(record.current_transition)
  end

  test 'can_transition_to? is true for permitted transitions from current state' do
    assert(record.can_transition_to?('pending_submission'))
    assert(record.can_transition_to?('failed'))
  end

  test 'can_transition_to? is false for transitions not in the graph' do
    assert_not(record.can_transition_to?('submitted'))
    assert_not(record.can_transition_to?('paid_out'))
    assert_not(record.can_transition_to?('nonexistent'))
  end

  test 'can_transition_to? is false from a terminal state' do
    record.transition_to!('failed')

    assert_not(record.can_transition_to?('pending'))
    assert_not(record.can_transition_to?('submitted'))
  end

  test 'transition_to! creates a transition with to_state and most_recent set' do
    assert_difference -> { record.transitions.count }, 1 do
      record.transition_to!('pending_submission')
    end

    transition = record.current_transition

    assert_equal('pending_submission', transition.to_state)
    assert(transition.most_recent)
    assert_equal('pending_submission', record.current_state)
  end

  test 'transition_to! unsets most_recent on the previous transition' do
    record.transition_to!('pending_submission')
    previous = record.current_transition

    record.transition_to!('submitted')

    assert_nil(previous.reload.most_recent)
    assert_equal('submitted', record.current_state)
    assert_equal(1, record.transitions.where(most_recent: true).count)
  end

  test 'transition_to! assigns monotonically increasing sort_keys' do
    record.transition_to!('pending_submission')
    record.transition_to!('submitted')
    record.transition_to!('paid_out')

    sort_keys = record.transitions.pluck(:sort_key)

    assert_equal(sort_keys.sort, sort_keys)
    assert_equal(sort_keys.uniq, sort_keys)
    assert_equal(3, sort_keys.size)
  end

  test 'transition_to! persists metadata' do
    record.transition_to!('pending_submission', metadata: { 'reason' => 'manual' })

    assert_equal({ 'reason' => 'manual' }, record.current_transition.metadata)
  end

  test 'transition_to! defaults metadata to an empty hash' do
    record.transition_to!('pending_submission')

    assert_equal({}, record.current_transition.metadata)
  end

  test 'transition_to! raises InvalidTransition for a disallowed target' do
    assert_raises(ModelConcerns::Stateful::InvalidTransition) do
      record.transition_to!('paid_out')
    end

    assert_equal(0, record.transitions.count)
    assert_equal('pending', record.current_state)
  end

  test 'transition_to! raises InvalidTransition from a terminal state' do
    record.transition_to!('failed')

    assert_raises(ModelConcerns::Stateful::InvalidTransition) do
      record.transition_to!('pending')
    end
  end

  test 'transitions association is ordered by sort_key ascending' do
    record.transition_to!('pending_submission')
    record.transition_to!('submitted')
    record.transition_to!('failed')

    assert_equal(%w[pending_submission submitted failed],
                 record.transitions.reload.pluck(:to_state))
  end

  test 'time_in_current_state is nil before any transition' do
    assert_nil(record.time_in_current_state)
  end

  test 'time_in_current_state returns elapsed time since the latest transition' do
    freeze_time do
      record.transition_to!('pending_submission')

      travel 30.seconds

      assert_in_delta(30.0, record.time_in_current_state, 1.0)
    end
  end

  test 'entered_state_at returns the first time the given state was entered' do
    first_time = Time.current

    travel_to(first_time) { record.transition_to!('pending_submission') }
    travel_to(first_time + 1.minute) { record.transition_to!('failed') }

    assert_in_delta(first_time, record.entered_state_at('pending_submission'), 1.second)
  end

  test 'entered_state_at is nil when the state was never entered' do
    assert_nil(record.entered_state_at('paid_out'))
  end

  test 'destroying the record destroys its transitions' do
    record.transition_to!('pending_submission')
    record.transition_to!('submitted')

    assert_difference -> { Transition.count }, -2 do
      record.destroy
    end
  end

  test 'state_graph and initial_state are exposed as class attributes' do
    assert_equal('pending', StatefulRecord.initial_state)
    assert_equal(%w[pending_submission failed], StatefulRecord.state_graph.fetch('pending'))
    assert_predicate(StatefulRecord.state_graph, :frozen?)
  end

  test 'state reads as current_state when nothing is pending' do
    assert_equal('pending', record.state)

    record.transition_to!('pending_submission')

    assert_equal('pending_submission', record.state)
  end

  test 'state reads as the pending value once assigned, until save clears it' do
    record.state = 'pending_submission'

    assert_equal('pending_submission', record.state)
    assert_equal('pending', record.current_state)
  end

  test 'state= followed by save records a transition' do
    assert_difference -> { record.transitions.count }, 1 do
      record.state = 'pending_submission'
      assert(record.save)
    end

    assert_equal('pending_submission', record.current_state)
    assert_nil(record.instance_variable_get(:@pending_state))
  end

  test 'update can change attributes and state in a single call' do
    assert(record.update(title: 'Renamed', state: 'pending_submission'))

    assert_equal('Renamed', record.reload.title)
    assert_equal('pending_submission', record.current_state)
  end

  test 'save fails with a validation error when the target state is unreachable' do
    record.state = 'paid_out'

    assert_not(record.valid?)
    assert(record.errors.added?(:state, :unreachable, from: 'pending', to: 'paid_out'))

    assert_no_difference -> { record.transitions.count } do
      assert_not(record.save)
    end

    assert_equal('pending', record.reload.current_state)
  end

  test 'state= to the current state is a no-op on save' do
    record.transition_to!('pending_submission')

    assert_no_difference -> { record.transitions.count } do
      record.state = 'pending_submission'
      assert(record.save)
    end
  end

  test 'state= passes transition_metadata from the host model' do
    StatefulRecord.define_method(:transition_metadata) { { 'reason' => 'attr-api' } }

    record.update!(state: 'pending_submission')

    assert_equal({ 'reason' => 'attr-api' }, record.current_transition.metadata)
  ensure
    StatefulRecord.remove_method(:transition_metadata)
  end

  class WildcardTest < ActiveSupport::TestCase
    with_model :WildcardRecord do
      table id: :uuid, default: -> { 'uuidv7()' } do |t|
        t.string :title
        t.timestamps
      end

      model do
        include ModelConcerns::Stateful

        stateful initial: 'draft',
                 graph: {
                   'draft' => :any,
                   'review' => %w[draft published],
                   'published' => [],
                   'archived' => []
                 }
      end
    end

    def record = @record ||= WildcardRecord.create!(title: 'Wildcard record')

    test 'can_transition_to? is true for any state defined in the graph' do
      assert(record.can_transition_to?('review'))
      assert(record.can_transition_to?('published'))
      assert(record.can_transition_to?('archived'))
    end

    test 'can_transition_to? is false for states not defined in the graph' do
      assert_not(record.can_transition_to?('nonexistent'))
    end

    test 'transition_to! permits any state defined in the graph' do
      record.transition_to!('published')

      assert_equal('published', record.current_state)
    end

    test 'transition_to! raises InvalidTransition for states not in the graph' do
      assert_raises(ModelConcerns::Stateful::InvalidTransition) do
        record.transition_to!('nonexistent')
      end
    end
  end

  # The `resolved_state_graph` hook lets a host model pick a different graph per record (e.g. one
  # per `type`). Here the graph is keyed by `kind`; the override indexes into it.
  class HookTest < ActiveSupport::TestCase
    with_model :HookRecord do
      table id: :uuid, default: -> { 'uuidv7()' } do |t|
        t.string :title
        t.string :kind
        t.timestamps
      end

      model do
        include ModelConcerns::Stateful

        stateful initial: 'start', graph: {
          'a' => { 'start' => %w[a_only], 'a_only' => [] },
          'b' => { 'start' => %w[b_only], 'b_only' => [] }
        }

        def resolved_state_graph = self.class.state_graph.fetch(kind, {})
      end
    end

    test 'resolves the graph for this record from its discriminator' do
      a = HookRecord.create!(title: 'A', kind: 'a')
      b = HookRecord.create!(title: 'B', kind: 'b')

      assert(a.can_transition_to?('a_only'))
      assert_not(a.can_transition_to?('b_only'))
      assert(b.can_transition_to?('b_only'))
      assert_not(b.can_transition_to?('a_only'))
    end

    test 'transition_to! enforces the resolved graph and rejects cross-graph targets' do
      a = HookRecord.create!(title: 'A', kind: 'a')
      a.transition_to!('a_only')

      assert_equal('a_only', a.current_state)
      assert_raises(ModelConcerns::Stateful::InvalidTransition) do
        HookRecord.create!(title: 'A2', kind: 'a').transition_to!('b_only')
      end
    end

    test 'a record with an unknown discriminator permits no transitions' do
      x = HookRecord.create!(title: 'X', kind: 'z')

      assert_not(x.can_transition_to?('a_only'))
      assert_raises(ModelConcerns::Stateful::InvalidTransition) do
        x.transition_to!('a_only')
      end
    end
  end

  # --- with_current_state ---------------------------------------------------------------------

  test 'with_current_state reads every state in one query' do
    a = StatefulRecord.create!(title: 'Moved').tap { it.transition_to!('pending_submission') }
    b = StatefulRecord.create!(title: 'Moved twice')
    b.transition_to!('pending_submission')
    b.transition_to!('submitted')
    never = StatefulRecord.create!(title: 'Never moved')

    states = nil
    assert_queries_count(1) do
      states = StatefulRecord.with_current_state.order(:title).map(&:current_state)
    end

    # 'Never moved' falls back to initial_state off a NULL alias rather than going and looking —
    # the row an inner join would have dropped entirely.
    assert_equal %w[pending_submission submitted pending], states
    assert_equal [a.id, b.id, never.id].sort,
                 StatefulRecord.with_current_state.map(&:id).sort
  end

  test 'with_current_state returns one row per record, not one per transition' do
    # The trap the LEFT JOIN condition exists for. Superseded transitions are marked
    # `most_recent: NULL`, not false, so a condition matching NULL matches all of them.
    record.transition_to!('pending_submission')
    record.transition_to!('submitted')
    record.transition_to!('paid_out')

    assert_equal 3, record.transitions.count
    # `.to_a.size`, not `.count`: a relation carrying a custom SELECT cannot be counted in SQL.
    # That is ordinary Rails rather than anything this scope does, and it is why the scope's own
    # docs point the count at the unscoped relation.
    assert_equal 1, StatefulRecord.with_current_state.where(id: record.id).to_a.size
  end

  test 'a preloaded record does not keep reporting the state it was loaded with' do
    # The preloaded alias is a cache, and the only thing invalidating it is `lock!` inside
    # `transition_to!` — `reload` re-runs the query without the custom SELECT, so the attribute
    # stops existing and `current_state` goes back to asking. That is load-bearing and entirely
    # implicit: drop the lock and every list that preloads would keep rendering the state each row
    # had when the page was built, silently and only after a write.
    record.transition_to!('pending_submission')
    loaded = StatefulRecord.with_current_state.find_by(id: record.id)
    assert_equal 'pending_submission', loaded.current_state

    loaded.transition_to!('submitted')

    assert_equal 'submitted', loaded.current_state
    assert_not loaded.has_attribute?(ModelConcerns::Stateful::CURRENT_STATE_ALIAS),
               'the stale alias survived the write, so current_state is now a cache nobody clears'
  end

  test 'current_state without the scope still works, so the optimisation is optional' do
    record.transition_to!('pending_submission')

    assert_equal 'pending_submission', StatefulRecord.find(record.id).current_state
  end
end
