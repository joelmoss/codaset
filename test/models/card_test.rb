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

  # There is no "project without an organisation" case to test on its own: a card that names a
  # project and nothing else is defaulted to its creator's personal organisation, which the
  # project does not belong to, so it fails as an ordinary mismatch.
  test 'a project with no organisation of its own falls back to personal, and mismatches' do
    project = Project.create!(name: 'Marketing site', organisation: organisations(:acme))
    card = Card.new(title: 'Unfiled project', type: :feature, creator: users(:one),
                    project: project)

    assert_not card.valid?
    assert_equal users(:one).personal_organisation, card.organisation
    assert card.errors.added?(:project, :organisation_mismatch)
  end

  test 'a card with no organisation lands in its creator personal one' do
    card = Card.create!(title: 'Personal note', type: :feature, creator: users(:one))

    assert_equal users(:one).personal_organisation, card.reload.organisation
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

  test 'an organisation cannot be changed, added or removed once the card exists' do
    card = personal_card(organisation: organisations(:acme))

    card.organisation = organisations(:globex)
    assert_not_predicate card, :valid?
    assert card.errors.added?(:organisation_id, :immutable)

    card.organisation = nil
    assert_not_predicate card, :valid?
    assert card.errors.added?(:organisation_id, :immutable)

    adopted = personal_card
    adopted.organisation = organisations(:acme)
    assert_not_predicate adopted, :valid?
    assert adopted.errors.added?(:organisation_id, :immutable)
  end

  test 'a card still moves between the projects of its own organisation' do
    one = Project.create!(name: 'One', organisation: organisations(:acme))
    two = Project.create!(name: 'Two', organisation: organisations(:acme))
    card = personal_card(organisation: organisations(:acme), project: one)

    assert card.update(project: two)
    assert_equal two, card.reload.project
  end

  # --- Position: pipeline x lane ------------------------------------------------------------------

  # No organisation given, so it lands in users(:one)'s personal one — which is what a card
  # belonging to nobody but its author means now. See Organisation.
  def personal_card(**attrs)
    Card.create!({ title: 'A card', type: :bug, creator: users(:one) }.merge(attrs))
  end

  test 'a new card starts in triage with no pipeline' do
    card = personal_card

    assert_equal 'triage', card.current_state
    assert_nil card.pipeline
  end

  test 'a card with no project is offered the system pipelines' do
    assert_equal Pipeline::DEFAULT_NAMES, personal_card.available_pipelines.map(&:name)
  end

  # The memo key and project_id are both nil here, so a guard comparing them would report a hit on
  # the first call and hand back an uninitialised ivar — and every `.first` would raise on nil.
  test 'available_pipelines is a list, not nil, on a projectless card first call' do
    assert_kind_of Pipeline, Card.new(title: 'x', creator: users(:one)).available_pipelines.first
  end

  test 'a project is offered its own pipelines, not the system set' do
    project = Project.create!(name: 'Roadrunner', organisation: organisations(:acme))
    card = personal_card(organisation: organisations(:acme), project:)

    assert_equal Pipeline::DEFAULT_NAMES, card.available_pipelines.map(&:name)
    assert_equal [project.id], card.available_pipelines.map(&:project_id).uniq
  end

  test 'card type no longer gates which pipelines a card may enter' do
    bug = personal_card(type: :bug)
    bug.update!(pipeline_id: pipelines(:system_plan).id, state: 'todo')

    assert_equal 'plan', bug.pipeline.name
  end

  # The self-edges in LANE_GRAPH are what make this work: transition_to! re-checks the graph, so
  # without 'todo' => [... 'todo' ...] a move that keeps the lane raises InvalidTransition.
  test 'a pipeline move that restates its lane records a transition' do
    card = personal_card
    card.update!(pipeline_id: pipelines(:system_plan).id, state: 'todo')

    assert_difference -> { card.transitions.count }, 1 do
      card.update!(pipeline_id: pipelines(:system_dev).id, state: 'todo')
    end

    assert_equal 'dev', card.pipeline.name
    assert_equal 'todo', card.current_state
  end

  # The one above names the lane it is already in, so it never exercises the pipeline-only path.
  # This one omits `state:` entirely, which is the case `pipeline_id=` has to queue the lane for:
  # Stateful keys its pending machinery off `@pending_state`, so with nothing queued the move is
  # dropped as "no change" — no transition, no error, and the card simply does not move.
  test 'a pipeline move with no lane named keeps the lane and records a transition' do
    card = personal_card
    card.update!(pipeline_id: pipelines(:system_plan).id, state: 'todo')

    assert_difference -> { card.transitions.count }, 1 do
      card.update!(pipeline_id: pipelines(:system_dev).id)
    end

    assert_equal 'dev', card.pipeline.name
    assert_equal 'todo', card.current_state
  end

  test 'a card hands back where it sits as one value' do
    card = personal_card
    card.update!(pipeline_id: pipelines(:system_dev).id, state: 'doing')

    assert_equal Card::Position.new(pipeline: pipelines(:system_dev), lane: 'doing'), card.position
  end

  test 'a card that has never moved is at triage' do
    assert_equal Card::Position.triage, personal_card.position
  end

  # `position` loads the pipeline; `position_label` renders the same thing off the alias, so a list
  # pays one query rather than one per row. Both must agree, or the card page and the list would
  # disagree about the same card.
  test 'the label matches the position it describes' do
    card = personal_card
    card.update!(pipeline_id: pipelines(:system_dev).id, state: 'doing')

    assert_equal card.position.to_s, card.position_label
    assert_equal 'dev · doing', card.position_label
  end

  test 'the label reads bare triage, with no pipeline' do
    assert_equal 'triage', personal_card.position_label
  end

  test 'a list renders its labels without a query per row' do
    3.times { personal_card.update!(pipeline_id: pipelines(:system_dev).id, state: 'doing') }
    cards = Card.with_current_position.to_a

    assert_queries_count(0) { cards.each(&:position_label) }
  end

  test 'assigning the same pipeline and lane again records nothing' do
    card = personal_card
    card.update!(pipeline_id: pipelines(:system_plan).id, state: 'todo')

    assert_no_difference -> { card.transitions.count } do
      card.update!(pipeline_id: pipelines(:system_plan).id, state: 'todo')
    end
  end

  test 'triage requires no pipeline, and every other lane requires one' do
    card = personal_card

    card.assign_attributes(pipeline_id: pipelines(:system_dev).id, state: 'triage')
    assert_not_predicate card, :valid?
    assert card.errors.added?(:state, :triage_requires_no_pipeline)

    card = personal_card
    card.state = 'todo'
    assert_not_predicate card, :valid?
    assert card.errors.added?(:state, :lane_requires_pipeline)
  end

  test 'a card can be sent back to triage, which clears its pipeline' do
    card = personal_card
    card.update!(pipeline_id: pipelines(:system_dev).id, state: 'doing')
    card.update!(pipeline_id: nil, state: 'triage')

    assert_equal 'triage', card.current_state
    assert_nil card.pipeline
  end

  test 'a pipeline outside the card available set is rejected' do
    project = Project.create!(name: 'Roadrunner', organisation: organisations(:acme))
    foreign = project.pipelines.in_order.first
    card = personal_card # no project, so only the system set is available

    card.assign_attributes(pipeline_id: foreign.id, state: 'todo')

    assert_not_predicate card, :valid?
    assert card.errors.added?(:pipeline_id, :unavailable)
  end

  test 'an archived pipeline cannot be entered' do
    project = Project.create!(name: 'Roadrunner', organisation: organisations(:acme))
    dev = project.pipelines.find_by!(name: 'dev')
    dev.update!(archived_at: Time.current)
    card = personal_card(organisation: organisations(:acme), project:)

    card.assign_attributes(pipeline_id: dev.id, state: 'todo')

    assert_not_predicate card, :valid?
    assert card.errors.added?(:pipeline_id, :unavailable)
  end

  test 'a card already in an archived pipeline can still change lane and leave' do
    project = Project.create!(name: 'Roadrunner', organisation: organisations(:acme))
    dev = project.pipelines.find_by!(name: 'dev')
    card = personal_card(organisation: organisations(:acme), project:)
    card.update!(pipeline_id: dev.id, state: 'todo')
    dev.update!(archived_at: Time.current)

    card.update!(state: 'doing')
    assert_equal 'doing', card.current_state

    card.update!(pipeline_id: nil, state: 'triage')
    assert_nil card.pipeline
  end

  # --- Pausing --------------------------------------------------------------------------------

  test 'pausing works from doing in any pipeline' do
    card = personal_card
    card.update!(pipeline_id: pipelines(:system_qa).id, state: 'doing')

    assert_predicate card, :pausable?
    card.update!(state: 'paused')
    assert_equal 'paused', card.current_state
    assert_equal 'qa', card.pipeline.name
  end

  test 'pausing is rejected from any lane but doing' do
    card = personal_card
    card.update!(pipeline_id: pipelines(:system_dev).id, state: 'todo')

    assert_not_predicate card, :pausable?
    card.state = 'paused'
    assert_not_predicate card, :valid?
  end

  test 'a paused card resumes to doing in the same pipeline' do
    card = personal_card
    card.update!(pipeline_id: pipelines(:system_dev).id, state: 'doing')
    card.update!(state: 'paused')

    assert_equal Card::Position.new(pipeline: card.pipeline, lane: 'doing'),
                 card.recommended_next_position
  end

  test 'pausing cannot change pipeline at the same time' do
    card = personal_card
    card.update!(pipeline_id: pipelines(:system_dev).id, state: 'doing')

    card.assign_attributes(pipeline_id: pipelines(:system_qa).id, state: 'paused')

    assert_not_predicate card, :valid?
    assert card.errors.added?(:state, :pause_changes_pipeline)
  end

  # --- Advance --------------------------------------------------------------------------------

  test 'recommended_next_position walks lanes then crosses to the next pipeline' do
    card = personal_card
    plan, dev = Pipeline.system.in_order.first(2)

    assert_equal Card::Position.new(pipeline: plan, lane: 'todo'), card.recommended_next_position

    card.update!(pipeline_id: plan.id, state: 'todo')
    assert_equal Card::Position.new(pipeline: plan, lane: 'doing'), card.recommended_next_position

    card.update!(state: 'doing')
    assert_equal Card::Position.new(pipeline: plan, lane: 'done'), card.recommended_next_position

    card.update!(state: 'done')
    assert_equal Card::Position.new(pipeline: dev, lane: 'todo'), card.recommended_next_position
  end

  # Nothing is terminal: closure, not position, is what finishes a card.
  test 'done in the last pipeline has no next step but is still movable' do
    card = personal_card
    last = Pipeline.system.in_order.last
    card.update!(pipeline_id: last.id, state: 'done')

    assert_nil card.recommended_next_position
    card.update!(state: 'todo')
    assert_equal 'todo', card.current_state
  end

  test 'only done in the last pipeline counts as a finished workflow' do
    card = personal_card
    first, *, last = Pipeline.system.in_order.to_a

    card.update!(pipeline_id: first.id, state: 'done')
    assert_not_predicate card, :finished_workflow?

    card.update!(pipeline_id: last.id, state: 'doing')
    assert_not_predicate card, :finished_workflow?

    card.update!(state: 'done')
    assert_predicate card, :finished_workflow?

    card.close!(reason: :complete, by: users(:one))
    assert_not_predicate card, :finished_workflow?
  end

  test 'done in an archived pipeline is not a finished workflow' do
    project = Project.create!(name: 'Roadrunner', organisation: organisations(:acme))
    first = project.pipelines.in_order.first
    card = personal_card(organisation: organisations(:acme), project:)
    card.update!(pipeline_id: first.id, state: 'done')
    first.update!(archived_at: Time.current)
    card = Card.find(card.id)

    assert_equal [first, 'done'], [card.pipeline, card.current_state]
    assert_nil card.next_pipeline
    assert_not_predicate card, :finished_workflow?
  end

  test 'recommended_next_position is nil when the project has no active pipelines' do
    project = Project.create!(name: 'Roadrunner', organisation: organisations(:acme))
    project.pipelines.each { it.update!(archived_at: Time.current) }
    card = personal_card(organisation: organisations(:acme), project:)

    assert_nil card.recommended_next_position
  end

  # --- Closure ---------------------------------------------------------------------------------

  test 'closing preserves position and reopening restores it' do
    card = personal_card
    card.update!(pipeline_id: pipelines(:system_dev).id, state: 'doing')

    card.close!(reason: :duplicate, by: users(:one))
    assert_predicate card, :closed?
    assert_equal 'doing', card.current_state
    assert_equal 'dev', card.pipeline.name

    card.reopen!
    assert_not_predicate card, :closed?
    assert_equal 'doing', card.current_state
    assert_equal 'dev', card.pipeline.name
  end

  test 'a closed card rejects position changes' do
    card = personal_card
    card.update!(pipeline_id: pipelines(:system_dev).id, state: 'doing')
    card.close!(reason: :complete, by: users(:one))

    card.state = 'done'
    assert_not_predicate card, :valid?
    assert card.errors.added?(:state, :closed)
  end

  test 'a closed card has no recommended next position' do
    card = personal_card
    card.update!(pipeline_id: pipelines(:system_dev).id, state: 'doing')
    card.close!(reason: :unplanned, by: users(:one))

    assert_nil card.recommended_next_position
  end

  # --- Project reassignment --------------------------------------------------------------------

  # Written through record_transition! rather than the attributes API, because the graph would
  # refuse paused -> triage and the closed guard would refuse it outright — yet neither may leave
  # the card pointing at a pipeline its new project does not own.
  test 'changing project resets a paused card to triage' do
    project = Project.create!(name: 'Roadrunner', organisation: organisations(:acme))
    card = personal_card(organisation: organisations(:acme))
    card.update!(pipeline_id: pipelines(:system_dev).id, state: 'doing')
    card.update!(state: 'paused')

    card.update!(project:)

    assert_equal 'triage', card.reload.current_state
    assert_nil card.pipeline
  end

  test 'changing project resets a closed card to triage' do
    project = Project.create!(name: 'Roadrunner', organisation: organisations(:acme))
    card = personal_card(organisation: organisations(:acme))
    card.update!(pipeline_id: pipelines(:system_dev).id, state: 'doing')
    card.close!(reason: :duplicate, by: users(:one))

    card.update!(project:)

    assert_equal 'triage', card.reload.current_state
    assert_nil card.pipeline
  end

  # --- Ownership --------------------------------------------------------------------------------

  test 'an assignee must be a member of the card organisation' do
    card = Card.new(title: 'x', type: :bug, creator: users(:one),
                    organisation: organisations(:acme), assignee: users(:two))
    assert_predicate card, :valid? # users(:two) is an acme member

    stranger = User.create!(email_address: 'stranger@example.com')
    card.assignee = stranger

    assert_not_predicate card, :valid?
    assert card.errors.added?(:assignee, :not_a_member)
  end

  test 'a personal card can only be assigned to its owner' do
    stranger = User.create!(email_address: 'stranger@example.com')
    card = Card.new(title: 'Mine', type: :bug, creator: users(:one), assignee: stranger)

    assert_not_predicate card, :valid?
    assert card.errors.added?(:assignee, :not_a_member)
    assert_predicate personal_card(assignee: users(:one)), :persisted?
  end

  # The three readings of Card::EDITABLE_ATTRIBUTES, checked against the names written out once
  # here rather than against the constant — re-deriving it would pass no matter what the three
  # sites did. Each of them drifting used to fail silently: a field missing from the form baseline
  # clobbers a concurrent edit, and one missing from the Lock allowlist is edited with no marker.
  test 'the controller, the form and the Lock channel all read the same editable attributes' do
    expected = %i[title type description organisation_id project_id assignee_id]

    assert_equal expected, Card::EDITABLE_ATTRIBUTES
    assert_equal expected, CardsController.new.send(:writable_attrs)
    assert_equal expected, Components::Card::Resource::Form::BASELINE_ATTRIBUTES

    # Plus `state`, which the form never renders — see Sync::LockChannel::FIELDS.
    assert_equal [*expected, :state].map(&:to_s).sort, Sync::LockChannel::FIELDS.sort
  end
end
