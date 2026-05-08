# frozen_string_literal: true

require 'test_helper'

class StatefulTest < ActiveSupport::TestCase
  setup do
    @card = Card.create!(title: 'Test card')
  end

  test 'current_state returns initial_state when no transitions exist' do
    assert_equal('pending', @card.current_state)
    assert_nil(@card.current_transition)
  end

  test 'can_transition_to? is true for permitted transitions from current state' do
    assert(@card.can_transition_to?('pending_submission'))
    assert(@card.can_transition_to?('failed'))
  end

  test 'can_transition_to? is false for transitions not in the graph' do
    assert_not(@card.can_transition_to?('submitted'))
    assert_not(@card.can_transition_to?('paid_out'))
    assert_not(@card.can_transition_to?('nonexistent'))
  end

  test 'can_transition_to? is false from a terminal state' do
    @card.transition_to!('failed')

    assert_not(@card.can_transition_to?('pending'))
    assert_not(@card.can_transition_to?('submitted'))
  end

  test 'transition_to! creates a transition with to_state and most_recent set' do
    assert_difference -> { @card.transitions.count }, 1 do
      @card.transition_to!('pending_submission')
    end

    transition = @card.current_transition

    assert_equal('pending_submission', transition.to_state)
    assert(transition.most_recent)
    assert_equal('pending_submission', @card.current_state)
  end

  test 'transition_to! unsets most_recent on the previous transition' do
    @card.transition_to!('pending_submission')
    previous = @card.current_transition

    @card.transition_to!('submitted')

    assert_nil(previous.reload.most_recent)
    assert_equal('submitted', @card.current_state)
    assert_equal(1, @card.transitions.where(most_recent: true).count)
  end

  test 'transition_to! assigns monotonically increasing sort_keys' do
    @card.transition_to!('pending_submission')
    @card.transition_to!('submitted')
    @card.transition_to!('paid_out')

    sort_keys = @card.transitions.pluck(:sort_key)

    assert_equal(sort_keys.sort, sort_keys)
    assert_equal(sort_keys.uniq, sort_keys)
    assert_equal(3, sort_keys.size)
  end

  test 'transition_to! persists metadata' do
    @card.transition_to!('pending_submission', metadata: { 'reason' => 'manual' })

    assert_equal({ 'reason' => 'manual' }, @card.current_transition.metadata)
  end

  test 'transition_to! defaults metadata to an empty hash' do
    @card.transition_to!('pending_submission')

    assert_equal({}, @card.current_transition.metadata)
  end

  test 'transition_to! raises InvalidTransition for a disallowed target' do
    assert_raises(ModelConcerns::Stateful::InvalidTransition) do
      @card.transition_to!('paid_out')
    end

    assert_equal(0, @card.transitions.count)
    assert_equal('pending', @card.current_state)
  end

  test 'transition_to! raises InvalidTransition from a terminal state' do
    @card.transition_to!('failed')

    assert_raises(ModelConcerns::Stateful::InvalidTransition) do
      @card.transition_to!('pending')
    end
  end

  test 'transitions association is ordered by sort_key ascending' do
    @card.transition_to!('pending_submission')
    @card.transition_to!('submitted')
    @card.transition_to!('failed')

    assert_equal(%w[pending_submission submitted failed], @card.transitions.reload.pluck(:to_state))
  end

  test 'time_in_current_state is nil before any transition' do
    assert_nil(@card.time_in_current_state)
  end

  test 'time_in_current_state returns elapsed time since the latest transition' do
    travel_to(Time.current) do
      @card.transition_to!('pending_submission')

      travel 30.seconds

      assert_in_delta(30.0, @card.time_in_current_state, 1.0)
    end
  end

  test 'entered_state_at returns the first time the given state was entered' do
    first_time = Time.current

    travel_to(first_time) { @card.transition_to!('pending_submission') }
    travel_to(first_time + 1.minute) { @card.transition_to!('failed') }

    assert_in_delta(first_time, @card.entered_state_at('pending_submission'), 1.second)
  end

  test 'entered_state_at is nil when the state was never entered' do
    assert_nil(@card.entered_state_at('paid_out'))
  end

  test 'destroying the record destroys its transitions' do
    @card.transition_to!('pending_submission')
    @card.transition_to!('submitted')

    assert_difference -> { Transition.count }, -2 do
      @card.destroy
    end
  end

  test 'state_graph and initial_state are exposed as class attributes' do
    assert_equal('pending', Card.initial_state)
    assert_equal(%w[pending_submission failed], Card.state_graph.fetch('pending'))
    assert(Card.state_graph.frozen?)
  end
end
