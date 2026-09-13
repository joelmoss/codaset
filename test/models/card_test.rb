# frozen_string_literal: true

require 'test_helper'

class CardTest < ActiveSupport::TestCase
  test 'rejects an organisation_id the current user is not a member of' do
    Current.set(session: users(:one).sessions.create!) do
      card = Card.new(title: 'x', type: :feature, creator: users(:one),
                      organisation_id: organisations(:globex).id)

      assert_not_predicate card, :valid?
      assert card.errors.added?(:organisation_id, :unauthorised)
    end
  end

  test 'accepts an organisation_id the current user is a member of' do
    Current.set(session: users(:one).sessions.create!) do
      card = Card.new(title: 'x', type: :feature, creator: users(:one),
                      organisation_id: organisations(:acme).id)

      assert_predicate card, :valid?
    end
  end

  test 'skips the membership check when no user is signed in (jobs/console)' do
    Current.set(session: nil) do
      card = Card.new(title: 'x', type: :feature, creator: users(:two),
                      organisation_id: organisations(:globex).id)

      assert_predicate card, :valid?
    end
  end

  test 'is valid with no organisation and no project' do
    card = Card.new(title: 'Loose card', type: :feature, creator: users(:one))
    assert_predicate card, :valid?
  end

  test 'is valid when organisation matches the project organisation' do
    project = Project.create!(name: 'Site relaunch', organisation: organisations(:acme))
    card = Card.new(
      title: 'Card on project',
      type: :feature,
      creator: users(:one),
      organisation: organisations(:acme),
      project: project
    )
    assert_predicate card, :valid?
  end

  test 'is invalid when a project is selected without an organisation' do
    project = Project.create!(name: 'Marketing site', organisation: organisations(:acme))
    card = Card.new(title: 'Orphan project', type: :feature, creator: users(:one),
                    project: project)

    assert_not card.valid?
    assert card.errors.added?(:project, :requires_organisation)
  end

  test 'is invalid when project belongs to a different organisation' do
    project = Project.create!(name: 'Globex roadmap', organisation: organisations(:globex))
    card = Card.new(
      title: 'Cross-org card',
      type: :feature,
      creator: users(:one),
      organisation: organisations(:acme),
      project: project
    )

    assert_not card.valid?
    assert card.errors.added?(:project, :organisation_mismatch)
  end

  # --- Type changes vs. the per-type graph ------------------------------------------------------

  test 'changing type is rejected when the new workflow has no such state' do
    feature = Card.create!(title: 'Shiny', type: :feature, creator: users(:one))
    feature.transition_to!('plan:doing')

    feature.type = :bug

    # A bug's pipeline has no planning phase. Allowing this would leave the card in a state its own
    # graph does not contain, which makes every future transition look up an empty permitted set —
    # immovable, with nothing raised to say why.
    assert_not feature.valid?
    assert feature.errors.added?(:type, :unsupported_state, state: 'plan:doing')
  end

  test 'changing type is allowed when both workflows share the state' do
    feature = Card.create!(title: 'Shiny', type: :feature, creator: users(:one))
    feature.transition_to!('dev:todo')

    feature.type = :bug

    assert_predicate feature, :valid?
    assert feature.save
    assert_predicate feature.reload, :bug?
    assert_equal 'dev:todo', feature.current_state
  end

  test 'changing type and state together is still rejected from a state the new type lacks' do
    feature = Card.create!(title: 'Shiny', type: :feature, creator: users(:one))
    feature.transition_to!('plan:doing')

    feature.assign_attributes(type: :bug, state: 'dev:todo')

    # There is no correct destination for a plan:doing bug, so the move has to happen in two steps:
    # into a state both workflows share, then the type change.
    assert_not feature.valid?
    assert feature.errors.added?(:state, :unreachable, from: 'plan:doing', to: 'dev:todo')
  end

  test 'a card already stranded in a foreign state stays saveable' do
    feature = Card.create!(title: 'Shiny', type: :feature, creator: users(:one))
    feature.transition_to!('plan:doing')
    # How such a row gets there: a save that skipped validation, or a graph edited after the fact.
    feature.type = :bug
    feature.save(validate: false)

    # The guard only fires while the type is changing. Firing on every save would lock an existing
    # bad row out of every future edit, including the rename that might precede fixing it.
    feature.reload.title = 'Renamed'
    assert_predicate feature, :valid?
  end

  # --- Per-type workflows -------------------------------------------------------------------------

  test 'a bug rejects planning states (cross-type guard)' do
    bug = Card.create!(title: 'Crash', type: :bug, creator: users(:one))

    assert_not bug.can_transition_to?('plan:todo')
    assert_raises(ModelConcerns::Stateful::InvalidTransition) do
      bug.transition_to!('plan:doing')
    end
  end

  test 'a bug reaches dev, qa and deploy states' do
    bug = Card.create!(title: 'Crash', type: :bug, creator: users(:one))

    assert bug.can_transition_to?('dev:todo')
    assert bug.can_transition_to?('qa:done')
    assert bug.can_transition_to?('deploy:production:done')
  end

  test 'a feature reaches planning states' do
    feature = Card.create!(title: 'Shiny', type: :feature, creator: users(:one))

    assert feature.can_transition_to?('plan:todo')
    feature.transition_to!('plan:doing')
    assert_equal 'plan:doing', feature.current_state
  end

  test 'movement is free within a type, including backwards' do
    feature = Card.create!(title: 'Shiny', type: :feature, creator: users(:one))
    feature.transition_to!('dev:done')

    assert feature.can_transition_to?('plan:todo')
  end

  test 'closed cards are reopenable' do
    feature = Card.create!(title: 'Shiny', type: :feature, creator: users(:one))
    feature.transition_to!('closed:complete')

    assert feature.can_transition_to?('dev:todo')
  end

  test 'deploy:production:done is terminal' do
    bug = Card.create!(title: 'Crash', type: :bug, creator: users(:one))
    bug.transition_to!('deploy:production:done')

    assert_not bug.can_transition_to?('deploy:production:todo')
    assert_raises(ModelConcerns::Stateful::InvalidTransition) do
      bug.transition_to!('dev:todo')
    end
  end

  test 'recommended_next_state follows the type pipeline' do
    bug = Card.create!(title: 'Crash', type: :bug, creator: users(:one))
    feature = Card.create!(title: 'Shiny', type: :feature, creator: users(:one))

    assert_equal 'dev:todo', bug.recommended_next_state # bug skips planning
    assert_equal 'plan:todo', feature.recommended_next_state

    bug.transition_to!('dev:doing')
    assert_equal 'dev:done', bug.recommended_next_state
  end

  test 'recommended_next_state resumes a paused card to its phase doing lane' do
    feature = Card.create!(title: 'Shiny', type: :feature, creator: users(:one))
    feature.transition_to!('dev:paused')

    assert_equal 'dev:doing', feature.recommended_next_state
  end

  test 'recommended_next_state is nil at the terminal, when closed, and when typeless' do
    bug = Card.create!(title: 'Crash', type: :bug, creator: users(:one))
    bug.transition_to!('deploy:production:done')
    assert_nil bug.recommended_next_state

    closed = Card.create!(title: 'Dup', type: :bug, creator: users(:one))
    closed.transition_to!('closed:duplicate')
    assert_nil closed.recommended_next_state

    assert_nil Card.new(title: 'No type', creator: users(:one)).recommended_next_state
  end

  test 'pausable_state returns the phase paused lane from a :doing lane' do
    bug = Card.create!(title: 'Crash', type: :bug, creator: users(:one))
    bug.transition_to!('dev:doing')
    assert_equal 'dev:paused', bug.pausable_state

    feature = Card.create!(title: 'Shiny', type: :feature, creator: users(:one))
    feature.transition_to!('plan:doing')
    assert_equal 'plan:paused', feature.pausable_state
  end

  test 'pausable_state is nil outside a pausable :doing lane' do
    bug = Card.create!(title: 'Crash', type: :bug, creator: users(:one))
    assert_nil bug.pausable_state          # triage

    bug.transition_to!('dev:done')
    assert_nil bug.pausable_state          # done, not doing

    bug.transition_to!('qa:doing')
    assert_nil bug.pausable_state          # qa has no paused lane

    bug.transition_to!('dev:paused')
    assert_nil bug.pausable_state          # already paused
  end
end
