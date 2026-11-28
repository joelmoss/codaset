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

  # --- Position: one status in a workflow -------------------------------------------------------

  # No organisation given, so it lands in users(:one)'s personal one — which is what a card
  # belonging to nobody but its author means now. See Organisation.
  def personal_card(**attrs)
    Card.create!({ title: 'A card', type: :bug, creator: users(:one) }.merge(attrs))
  end

  def acme_card(**attrs)
    personal_card(organisation: organisations(:acme), **attrs)
  end

  test 'a card with no project starts on its organisation default workflow, in its entry status' do
    card = personal_card

    assert_equal workflows(:personal_one_todo), card.workflow
    assert_equal statuses(:personal_one_todo), card.status
  end

  test 'a card in a project starts on the project default workflow' do
    other = Workflow.create_from_template!(:team_kanban, organisation: organisations(:acme))
    project = Project.create!(name: 'Kanban', organisation: organisations(:acme),
                              default_workflow: other)

    card = acme_card(project:)

    assert_equal other, card.workflow
    assert_equal 'Backlog', card.status.name
  end

  test 'a workflow with a Triage status starts its cards there' do
    assert_equal statuses(:acme_triage), acme_card.status
  end

  test 'creating a card records where it started as its first transition' do
    card = personal_card

    assert_equal [statuses(:personal_one_todo).id], card.transitions.map(&:to_state)
  end

  test 'a card created straight into a status records one transition, naming it' do
    card = acme_card(state: statuses(:acme_build_doing).id)

    assert_equal statuses(:acme_build_doing), card.status
    assert_equal [statuses(:acme_build_doing).id], card.transitions.map(&:to_state)
  end

  test 'moving a card writes a transition naming the status' do
    card = acme_card

    card.update!(state: statuses(:acme_plan_doing).id)

    assert_equal statuses(:acme_plan_doing), card.reload.status
    assert_equal statuses(:acme_plan_doing).id, card.current_transition.to_state
  end

  test 'movement is free: any status of the workflow reaches any other' do
    card = acme_card(state: statuses(:acme_build_done).id)

    assert card.update(state: statuses(:acme_triage).id)
    assert card.update(state: statuses(:acme_on_hold).id)
    assert card.update(state: statuses(:acme_plan_todo).id)
    assert_equal statuses(:acme_plan_todo), card.reload.status
  end

  test 'a status from another workflow is refused' do
    card = acme_card

    assert_not card.update(state: statuses(:globex_done).id)
    assert card.errors.added?(:state, :unreachable, from: statuses(:acme_triage).id,
                                                    to: statuses(:globex_done).id)
  end

  test 'an archived status cannot be entered, and a card already in one can leave' do
    card = acme_card(state: statuses(:acme_plan_doing).id)
    statuses(:acme_plan_doing).update!(archived_at: Time.current)
    statuses(:acme_build_doing).update!(archived_at: Time.current)

    assert_not card.update(state: statuses(:acme_build_doing).id)
    assert card.reload.update(state: statuses(:acme_build_todo).id)
  end

  test 'history names each status, even after it is archived' do
    card = acme_card
    card.update!(state: statuses(:acme_plan_doing).id)
    card.update!(state: statuses(:acme_build_todo).id)
    statuses(:acme_plan_doing).update!(archived_at: Time.current, name: 'Renamed then archived')

    assert_equal(['Triage', 'Renamed then archived', 'To do'],
                 card.reload.transitions.map { it.status.name })
  end

  test 'a list reads every card status without a query per row' do
    acme_card(state: statuses(:acme_plan_doing).id)
    acme_card(state: statuses(:acme_build_doing).id)

    cards = Card.with_current_status.where(organisation: organisations(:acme)).to_a
    assert_no_queries { cards.each(&:status_label) }
    assert_equal ['Build · Doing', 'Plan · Doing'], cards.map(&:status_label).sort
  end

  # --- Advance, Pause, Resume ------------------------------------------------------------------

  test 'advance skips Triage and Waiting statuses and walks board order' do
    card = acme_card

    assert_equal statuses(:acme_plan_todo), card.advance_status
    card.update!(state: statuses(:acme_build_done).id)
    assert_nil card.advance_status
  end

  test 'pause moves an In progress card to a Waiting status, and resume returns it' do
    card = acme_card(state: statuses(:acme_build_doing).id)

    assert_equal statuses(:acme_on_hold), card.pause_status
    card.update!(state: card.pause_status.id)

    assert_nil card.pause_status
    assert_equal statuses(:acme_build_doing), card.resume_status
  end

  test 'a card that is not In progress cannot be paused' do
    assert_nil acme_card(state: statuses(:acme_plan_todo).id).pause_status
  end

  test 'a card in a final Done status has finished its workflow' do
    card = acme_card(state: statuses(:acme_plan_done).id)
    assert_not_predicate card, :finished_workflow?

    card.update!(state: statuses(:acme_build_done).id)
    assert_predicate card, :finished_workflow?
  end

  test 'finishing follows the final flag, not board order' do
    statuses(:acme_build_done).update!(final: false)
    statuses(:acme_plan_done).update!(final: true)

    assert_predicate acme_card(state: statuses(:acme_plan_done).id), :finished_workflow?
    assert_not_predicate acme_card(state: statuses(:acme_build_done).id), :finished_workflow?
  end

  test 'a card arriving in a status that closes cards is closed with its outcome' do
    statuses(:acme_build_done).update!(closes_with_outcome: outcomes(:acme_shipped))
    card = acme_card(state: statuses(:acme_build_doing).id)

    Current.set(session: users(:one).sessions.create!) do
      card.update!(state: statuses(:acme_build_done).id)
    end

    card.reload
    assert_predicate card, :closed?
    assert_equal outcomes(:acme_shipped), card.outcome
    assert_equal users(:one), card.closed_by
    assert_equal statuses(:acme_build_done), card.status
  end

  test 'a board move into a closing status closes the card' do
    statuses(:acme_build_done).update!(closes_with_outcome: outcomes(:acme_shipped))
    project = Project.create!(name: 'Relaunch', organisation: organisations(:acme))
    card = acme_card(project:, state: statuses(:acme_build_doing).id)

    assert card.move_on_board(state: statuses(:acme_build_done).id)
    assert_equal outcomes(:acme_shipped), card.reload.outcome
  end

  test 'a system move into a closing status leaves the card open' do
    statuses(:acme_build_done).update!(closes_with_outcome: outcomes(:acme_shipped))
    card = acme_card(state: statuses(:acme_build_doing).id)

    card.record_transition!(statuses(:acme_build_done).id)
    assert_not_predicate card.reload, :closed?
  end

  # --- Closure ---------------------------------------------------------------------------------

  test 'closing records an outcome and keeps the status; reopening changes nothing else' do
    card = acme_card(state: statuses(:acme_build_doing).id)

    card.close!(outcome: outcomes(:acme_duplicate), by: users(:one))
    assert_predicate card.reload, :closed?
    assert_equal outcomes(:acme_duplicate), card.outcome
    assert_equal statuses(:acme_build_doing), card.status

    assert_no_difference -> { card.transitions.count } do
      card.reopen!
    end
    assert_not_predicate card.reload, :closed?
    assert_nil card.outcome
    assert_equal statuses(:acme_build_doing), card.status
  end

  test 'an outcome from another workflow is refused' do
    card = acme_card

    assert_not card.update(outcome: outcomes(:globex_shipped))
    assert card.errors.added?(:outcome, :not_in_workflow)
  end

  test 'a closed card rejects moves' do
    card = acme_card
    card.close!(outcome: outcomes(:acme_shipped), by: users(:one))

    card.state = statuses(:acme_plan_doing).id
    assert_not_predicate card, :valid?
    assert card.errors.added?(:state, :closed)
  end

  test 'a closed card has nowhere to advance' do
    card = acme_card
    card.close!(outcome: outcomes(:acme_shipped), by: users(:one))

    assert_nil card.advance_status
  end

  # --- Project reassignment --------------------------------------------------------------------

  test 'a card stays put when its new project uses the same workflow' do
    project = Project.create!(name: 'Roadrunner', organisation: organisations(:acme))
    card = acme_card(state: statuses(:acme_build_doing).id)

    card.update!(project:)

    assert_equal statuses(:acme_build_doing), card.reload.status
  end

  # Through record_transition!, so a closed card is moved too: it may not be left on a workflow its
  # project does not use.
  test 'a card moving to a project on another workflow lands in its category, else the start' do
    kanban = Workflow.create_from_template!(:team_kanban, organisation: organisations(:acme))
    project = Project.create!(name: 'Kanban', organisation: organisations(:acme),
                              default_workflow: kanban)
    doing = acme_card(state: statuses(:acme_build_doing).id)
    held = acme_card(state: statuses(:acme_on_hold).id)
    held.close!(outcome: outcomes(:acme_shipped), by: users(:one))

    doing.update!(project:)
    held.update!(project:)

    assert_equal 'In progress', doing.reload.status.name
    assert_equal kanban, held.reload.workflow
    assert_equal 'Backlog', held.status.name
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
