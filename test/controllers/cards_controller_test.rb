# frozen_string_literal: true

require 'test_helper'

class CardsControllerTest < ActionDispatch::IntegrationTest
  fixture 'default'

  setup do
    sign_in_as(fixture.user_one)
    @card = Card.create!(title: 'Plan onboarding', type: :feature, creator: fixture.user_one,
                         organisation_id: fixture.organisation_one.id)
  end

  test 'create accepts an assignee' do
    post cards_path,
         params: { card: { title: 'Wire payments', type: 'feature',
                           assignee_id: fixture.user_two.id,
                           organisation_id: fixture.organisation_one.id } }

    card = Card.find_by!(title: 'Wire payments')
    assert_equal fixture.user_two, card.assignee
  end

  test 'create rejects an organisation_id from an org the user is not a member of' do
    assert_no_difference -> { Card.count } do
      post cards_path, params: { card: {
        title: 'Cross-tenant card',
        type: 'feature',
        organisation_id: fixture.organisation_two.id
      } }
    end
    assert_response :unprocessable_entity
  end

  test 'update rejects an organisation_id from an org the user is not a member of' do
    patch card_path(@card),
          params: { card: { title: @card.title,
                            organisation_id: fixture.organisation_two.id } }

    assert_response :unprocessable_entity
    assert_equal fixture.organisation_one.id, @card.reload.organisation_id
  end

  test 'show 404s for cards in organisations the user is not a member of' do
    other = Current.set(session: nil) do
      Card.create!(title: 'Tenant two card', type: :feature, creator: fixture.user_two,
                   organisation_id: fixture.organisation_two.id)
    end

    get card_path(other)

    assert_response :not_found
  end

  test 'create accepts an organisation and a project from that organisation' do
    project = Project.create!(name: 'Onboarding', organisation: fixture.organisation_one)

    post cards_path, params: { card: {
      title: 'Scoped card',
      type: 'feature',
      organisation_id: fixture.organisation_one.id,
      project_id: project.id
    } }

    card = Card.find_by!(title: 'Scoped card')
    assert_equal fixture.organisation_one, card.organisation
    assert_equal project, card.project
  end

  test 'create rejects a project from a different organisation' do
    project = Project.create!(name: 'Globex thing', organisation: fixture.organisation_two)

    assert_no_difference -> { Card.count } do
      post cards_path, params: { card: {
        title: 'Cross-org',
        type: 'feature',
        organisation_id: fixture.organisation_one.id,
        project_id: project.id
      } }
    end

    assert_response :unprocessable_entity
  end

  test 'edit form lists projects with organisation tags so the JS can filter them' do
    project = Project.create!(name: 'Acme Roadmap', organisation: fixture.organisation_one)

    get edit_card_path(@card)

    assert_response :success
    assert_match(
      /<option[^>]+value="#{project.id}"[^>]+data-organisation-id="#{fixture.organisation_one.id}"/,
      response.body
    )
  end

  test 'update can assign and unassign the card' do
    patch card_path(@card),
          params: { card: { title: @card.title, assignee_id: fixture.user_two.id } }
    assert_equal fixture.user_two, @card.reload.assignee

    patch card_path(@card), params: { card: { title: @card.title, assignee_id: '' } }
    assert_nil @card.reload.assignee
  end

  test 'edit form renders the state select with the current state preselected' do
    @card.transition_to!('plan:todo')

    get edit_card_path(@card)

    assert_response :success
    assert_match(/select[^>]+name="card\[state\]"/, response.body)
    assert_match(/<option selected="selected" value="plan:todo"/, response.body)
  end

  test 'update transitions the card when state changes' do
    assert_difference -> { @card.transitions.count }, 1 do
      patch card_path(@card), params: { card: { title: @card.title, state: 'dev:doing' } }
    end

    assert_redirected_to card_path(@card)
    assert_equal 'dev:doing', @card.reload.current_state
    assert_equal({ 'actor_id' => fixture.user_one.id }, @card.current_transition.metadata)
  end

  test 'update does not record a transition when the state is unchanged' do
    @card.transition_to!('dev:todo')

    assert_no_difference -> { @card.transitions.count } do
      patch card_path(@card),
            params: { card: { title: 'Renamed', state: @card.current_state } }
    end

    assert_equal 'Renamed', @card.reload.title
    assert_equal 'dev:todo', @card.current_state
  end

  test 'update reports an invalid transition without persisting either change' do
    # A bug has no planning states, so plan:doing is unreachable regardless of free movement.
    bug = Card.create!(title: 'Crash', type: :bug, creator: fixture.user_one,
                       organisation_id: fixture.organisation_one.id)

    assert_no_difference -> { bug.transitions.count } do
      patch card_path(bug), params: { card: { title: 'Renamed', state: 'plan:doing' } }
    end

    assert_response :unprocessable_entity
    assert_equal 'triage', bug.reload.current_state
    assert_not_equal 'Renamed', bug.title
  end

  test 'update keeps the existing state when the model fails to save' do
    assert_no_difference -> { @card.transitions.count } do
      patch card_path(@card), params: { card: { title: '', state: 'plan:doing' } }
    end

    assert_response :unprocessable_entity
    assert_equal 'triage', @card.reload.current_state
  end

  test 'update accepts the kanban drag PATCH request shape (form-encoded XHR)' do
    # This is the exact request shape app/components/kanban/board/component.js
    # sends. If Rails ever changes its format negotiation here, the kanban
    # drag-and-drop UX breaks (406 / UnknownFormat) — this test fails first.
    @card.transition_to!('dev:todo')

    patch card_path(@card),
          params: { card: { state: 'dev:doing' } },
          headers: {
            'Accept' => 'text/html',
            'X-Requested-With' => 'XMLHttpRequest'
          }

    assert_response :redirect
    assert_equal 'dev:doing', @card.reload.current_state
  end

  test 'index defaults to phase=dev and renders only dev:* cards' do
    todo  = create_card_in('Dev todo card',  'dev:todo')
    doing = create_card_in('Dev doing card', 'dev:doing')
    done  = create_card_in('Dev done card',  'dev:done')
    plan  = create_card_in('Plan only',      'plan:todo')
    qa    = create_card_in('QA only',        'qa:todo')
    closed = create_card_in('Closed card',   'closed:complete')

    get cards_path

    assert_response :success
    assert_match todo.title,   response.body
    assert_match doing.title,  response.body
    assert_match done.title,   response.body
    assert_no_match(/#{Regexp.escape(plan.title)}/,   response.body)
    assert_no_match(/#{Regexp.escape(qa.title)}/,     response.body)
    assert_no_match(/#{Regexp.escape(closed.title)}/, response.body)
    assert_no_match(/#{Regexp.escape(@card.title)}/,  response.body) # @card is in triage
  end

  test 'index renders cards as draggable items with the data attributes the JS needs' do
    card = create_card_in('Drag me', 'dev:todo')

    get cards_path

    assert_response :success
    # `draggable` is an enumerated HTML attribute, not boolean: `<article draggable>`
    # (empty value) is invalid and falls back to `auto`, which makes <article> NOT
    # draggable. The literal string "true" is required.
    assert_match(/<article[^>]+draggable="true"/, response.body,
                 'cards must render with draggable="true" (string), not bare draggable')
    assert_match(/data-card-id="#{card.id}"/, response.body)
    assert_match(/data-card-state="dev:todo"/, response.body)
    assert_match(/<kanban-column[^>]+data-state="dev:todo"/, response.body)
    assert_match(/data-target="dropzone"/, response.body)
  end

  test 'index honours ?phase=plan and renders only plan:* cards' do
    plan_todo = create_card_in('Plan todo', 'plan:todo')
    dev_todo  = create_card_in('Dev todo',  'dev:todo')

    get cards_path(phase: 'plan')

    assert_response :success
    assert_match plan_todo.title, response.body
    assert_no_match(/#{Regexp.escape(dev_todo.title)}/, response.body)
  end

  test 'index honours ?phase=qa and renders only qa:* cards' do
    qa_doing  = create_card_in('QA doing',  'qa:doing')
    dev_doing = create_card_in('Dev doing', 'dev:doing')

    get cards_path(phase: 'qa')

    assert_response :success
    assert_match qa_doing.title, response.body
    assert_no_match(/#{Regexp.escape(dev_doing.title)}/, response.body)
  end

  test 'index falls back to phase=dev for unknown phase values' do
    dev_card  = create_card_in('Dev fallback card',  'dev:todo')
    plan_card = create_card_in('Plan no-show card',  'plan:todo')

    get cards_path(phase: 'junk')

    assert_response :success
    assert_match dev_card.title, response.body
    assert_no_match(/#{Regexp.escape(plan_card.title)}/, response.body)
  end

  test 'index does not include cards from organisations the user is not a member of' do
    other = Current.set(session: nil) do
      Card.create!(title: 'Tenant two dev card', type: :feature, creator: fixture.user_two,
                   organisation_id: fixture.organisation_two.id)
    end
    other.transition_to!('dev:todo')

    get cards_path

    assert_response :success
    assert_no_match(/#{Regexp.escape(other.title)}/, response.body)
  end

  test 'index renders an empty board with response 200 when no cards match' do
    # @card from setup is in triage; no other cards exist.
    get cards_path

    assert_response :success
  end

  test 'index returns top 50 per column with total count preserved in the badge' do
    51.times { |i| create_card_in("Filler #{i}", 'dev:todo') }

    get cards_path

    assert_response :success
    assert_match(/50 of 51/, response.body)
  end

  test 'index orders cards within a column by created_at DESC' do
    older = Card.create!(title: 'Older dev card', type: :feature, creator: fixture.user_one,
                         organisation_id: fixture.organisation_one.id)
    # update_columns intentionally skips callbacks/validations to backdate created_at
    # without re-running save logic.
    older.update_columns(created_at: 2.minutes.ago, updated_at: 2.minutes.ago) # rubocop:disable Rails/SkipsModelValidations
    older.transition_to!('dev:todo')

    newer = create_card_in('Newer dev card', 'dev:todo')

    get cards_path

    assert_response :success
    older_pos = response.body.index(older.title)
    newer_pos = response.body.index(newer.title)
    assert_not_nil older_pos, 'older card should be rendered'
    assert_not_nil newer_pos, 'newer card should be rendered'
    assert_operator newer_pos, :<, older_pos,
                    'newer card should appear before older card (created_at DESC)'
  end

  test 'index honours ?phase=deploy:staging and renders only deploy:staging:* cards' do
    staging = create_card_in('Staging card', 'deploy:staging:todo')
    dev     = create_card_in('Dev only', 'dev:todo')

    get cards_path(phase: 'deploy:staging')

    assert_response :success
    assert_match staging.title, response.body
    assert_no_match(/#{Regexp.escape(dev.title)}/, response.body)
  end

  test 'index honours ?phase=deploy:production and renders only deploy:production:* cards' do
    prod = create_card_in('Prod card', 'deploy:production:todo')
    dev  = create_card_in('Dev only', 'dev:todo')

    get cards_path(phase: 'deploy:production')

    assert_response :success
    assert_match prod.title, response.body
    assert_no_match(/#{Regexp.escape(dev.title)}/, response.body)
  end

  test 'edit form for a bug omits planning states from the select' do
    bug = create_bug
    bug.transition_to!('dev:todo')

    get edit_card_path(bug)

    assert_response :success
    assert_match(/value="dev:doing"/, response.body)
    assert_no_match(/value="plan:todo"/, response.body)
  end

  test 'edit form for a closed card still offers the state select (reopenable)' do
    @card.transition_to!('closed:complete')

    get edit_card_path(@card)

    assert_response :success
    assert_match(/name="card\[state\]"/, response.body)
    assert_match(/value="dev:todo"/, response.body)
  end

  test 'show renders the Advance control targeting the recommended next state' do
    @card.transition_to!('dev:todo')

    get card_path(@card)

    assert_response :success
    assert_match(/name="card\[state\]"[^>]+value="dev:doing"/, response.body)
    assert_match(/Advance/, response.body)
  end

  test 'show omits the Advance control at the terminal state' do
    @card.transition_to!('deploy:production:done')

    get card_path(@card)

    assert_response :success
    assert_no_match(/Advance/, response.body)
  end

  test 'the Advance control PATCHes the card to its recommended next state' do
    @card.transition_to!('dev:todo')

    patch card_path(@card), params: { card: { state: @card.recommended_next_state } }

    assert_redirected_to card_path(@card)
    assert_equal 'dev:doing', @card.reload.current_state
  end

  test 'show renders a Pause control from a :doing lane' do
    @card.transition_to!('dev:doing')

    get card_path(@card)

    assert_response :success
    assert_match(/name="card\[state\]"[^>]+value="dev:paused"/, response.body)
    assert_match(/Pause/, response.body)
  end

  test 'show omits the Pause control outside a :doing lane' do
    @card.transition_to!('dev:todo')

    get card_path(@card)

    assert_response :success
    assert_no_match(/Pause/, response.body)
  end

  test 'the Pause control PATCHes the card to its phase paused lane' do
    @card.transition_to!('dev:doing')

    patch card_path(@card), params: { card: { state: @card.pausable_state } }

    assert_redirected_to card_path(@card)
    assert_equal 'dev:paused', @card.reload.current_state
  end

  private

    def create_card_in(title, state)
      Card.create!(title: title, type: :feature, creator: fixture.user_one,
                   organisation_id: fixture.organisation_one.id)
          .tap { it.transition_to!(state) }
    end

    def create_bug
      Card.create!(title: 'Bug', type: :bug, creator: fixture.user_one,
                   organisation_id: fixture.organisation_one.id)
    end
end
