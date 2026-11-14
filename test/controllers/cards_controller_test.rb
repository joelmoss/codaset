# frozen_string_literal: true

require 'test_helper'

class CardsControllerTest < ActionDispatch::IntegrationTest
  setup do
    sign_in_as(users(:one))
    @card = Card.create!(title: 'Plan onboarding', type: :feature, creator: users(:one),
                         organisation_id: organisations(:acme).id)
  end

  test 'board drops persist order within a lane and between lanes' do
    project = Project.create!(name: 'Ordered board', organisation: organisations(:acme))
    @card.update!(project:)
    move_card(@card, 'dev', 'todo')
    others = %w[First Last].map do |title|
      card = Card.create!(title:, type: :feature, creator: users(:one), project:,
                          organisation: organisations(:acme))
      move_card(card, 'dev', 'doing')
      card
    end
    first, last = others
    first.update!(board_position: 1)
    last.update!(board_position: 2)

    patch card_path(@card), params: { card: { state: 'doing' }, before_card_id: last.id },
                            headers: { 'X-Sync-Request' => '1', 'Accept' => 'text/html' }
    assert_response :no_content
    assert_equal 'doing', @card.reload.current_state
    assert_equal [first.id, @card.id, last.id],
                 Card.where(id: [@card.id, *others.map(&:id)]).in_board_order.pluck(:id)

    transitions = @card.transitions.count
    patch card_path(@card), params: { card: { state: 'doing' }, before_card_id: first.id },
                            headers: { 'X-Sync-Request' => '1', 'Accept' => 'text/html' }
    assert_response :no_content
    assert_equal transitions, @card.transitions.count
    get cards_path(project_id: project.id, pipeline_id: @card.pipeline_id)
    assert_select '#dropzone-doing article', count: 3 do |cards|
      assert_equal([@card.id, first.id, last.id], cards.pluck('data-card-id'))
    end

    patch card_path(@card), params: { card: { state: 'doing' }, before_card_id: '' },
                            headers: { 'X-Sync-Request' => '1', 'Accept' => 'text/html' }
    assert_response :no_content
    assert_equal [first.id, last.id, @card.id],
                 Card.where(id: [@card.id, *others.map(&:id)]).in_board_order.pluck(:id)
  end

  test 'board rejects a destination anchor in a different lane atomically' do
    project = Project.create!(name: 'Stale anchor', organisation: organisations(:acme))
    @card.update!(project:)
    move_card(@card, 'dev', 'todo')
    patch card_path(@card), params: { card: { state: 'doing' }, before_card_id: @card.id },
                            headers: { 'X-Sync-Request' => '1', 'Accept' => 'text/html' }
    assert_response :unprocessable_content
    assert_equal 'todo', @card.reload.current_state
    assert_equal 0, @card.board_position
  end

  test 'dropping after the last visible card keeps a same-lane move visible' do
    project = Project.create!(name: 'Long lane', organisation: organisations(:acme))
    @card.update!(project:)
    move_card(@card, 'dev', 'todo')
    cards = Array.new(51) do |index|
      Card.create!(title: "Card #{index}", type: :feature, creator: users(:one), project:,
                   organisation: organisations(:acme), state: 'doing',
                   pipeline_id: @card.pipeline_id, board_position: index + 1)
    end
    moving = cards.first
    last_visible = cards[CardsController::PER_COLUMN_LIMIT - 1]

    patch card_path(moving),
          params: { card: { state: 'doing' }, before_card_id: '', after_card_id: last_visible.id },
          headers: { 'X-Sync-Request' => '1', 'Accept' => 'text/html' }

    assert_response :no_content
    assert_equal 50, moving.reload.board_position
    assert_equal 51, cards.last.reload.board_position
    get cards_path(project_id: project.id, pipeline_id: @card.pipeline_id)
    assert_select '#dropzone-doing article', count: 50 do |rendered|
      assert_equal moving.id, rendered.last['data-card-id']
    end
  end

  test 'cross-lane after-anchor inserts before hidden cards and rejects stale anchors' do
    project = Project.create!(name: 'After anchor', organisation: organisations(:acme))
    @card.update!(project:)
    move_card(@card, 'dev', 'todo')
    anchor = Card.create!(title: 'Anchor', type: :feature, creator: users(:one), project:,
                          organisation: organisations(:acme), state: 'doing',
                          pipeline_id: @card.pipeline_id, board_position: 1)
    successor = Card.create!(title: 'Successor', type: :feature, creator: users(:one), project:,
                             organisation: organisations(:acme), state: 'doing',
                             pipeline_id: @card.pipeline_id, board_position: 2)
    patch card_path(@card), params: { card: { state: 'doing' }, after_card_id: anchor.id },
                            headers: { 'X-Sync-Request' => '1', 'Accept' => 'text/html' }
    assert_response :no_content
    assert_equal 'doing', @card.reload.current_state
    assert_equal [anchor.id, @card.id, successor.id],
                 project.cards.where(id: [anchor.id, @card.id, successor.id])
                        .in_board_order.pluck(:id)

    anchor.update!(state: 'done')
    patch card_path(@card), params: { card: { state: 'todo' }, after_card_id: anchor.id },
                            headers: { 'X-Sync-Request' => '1', 'Accept' => 'text/html' }
    assert_response :unprocessable_content
    assert_equal 'doing', @card.reload.current_state
    assert_equal 2, @card.board_position

    patch card_path(@card),
          params: { card: { state: 'done' }, before_card_id: anchor.id, after_card_id: anchor.id },
          headers: { 'X-Sync-Request' => '1', 'Accept' => 'text/html' }
    assert_response :unprocessable_content
    assert_equal 'doing', @card.reload.current_state
  end

  test 'create accepts an assignee' do
    post cards_path,
         params: { card: { title: 'Wire payments', type: 'feature',
                           assignee_id: users(:two).id,
                           organisation_id: organisations(:acme).id } }

    card = Card.find_by!(title: 'Wire payments')
    assert_equal users(:two), card.assignee
  end

  test 'create rejects an organisation_id from an org the user is not a member of' do
    assert_no_difference -> { Card.count } do
      post cards_path, params: { card: {
        title: 'Cross-tenant card',
        type: 'feature',
        organisation_id: organisations(:globex).id
      } }
    end
    assert_response :unprocessable_entity
  end

  test 'update rejects an organisation_id from an org the user is not a member of' do
    patch card_path(@card),
          params: { card: { title: @card.title,
                            organisation_id: organisations(:globex).id } }

    assert_response :unprocessable_entity
    assert_equal organisations(:acme).id, @card.reload.organisation_id
  end

  test 'show 404s for cards in organisations the user is not a member of' do
    other = Current.set(session: nil) do
      Card.create!(title: 'Tenant two card', type: :feature, creator: users(:two),
                   organisation_id: organisations(:globex).id)
    end

    get card_path(other)

    assert_response :not_found
  end

  test 'create accepts an organisation and a project from that organisation' do
    project = Project.create!(name: 'Onboarding', organisation: organisations(:acme))

    post cards_path, params: { card: {
      title: 'Scoped card',
      type: 'feature',
      organisation_id: organisations(:acme).id,
      project_id: project.id
    } }

    card = Card.find_by!(title: 'Scoped card')
    assert_equal organisations(:acme), card.organisation
    assert_equal project, card.project
  end

  test 'create rejects a project from a different organisation' do
    project = Project.create!(name: 'Globex thing', organisation: organisations(:globex))

    assert_no_difference -> { Card.count } do
      post cards_path, params: { card: {
        title: 'Cross-org',
        type: 'feature',
        organisation_id: organisations(:acme).id,
        project_id: project.id
      } }
    end

    assert_response :unprocessable_entity
  end

  test 'edit form lists projects with organisation tags so the JS can filter them' do
    project = Project.create!(name: 'Acme Roadmap', organisation: organisations(:acme))

    get edit_card_path(@card)

    assert_response :success
    assert_select 'select#card_project_id option[value=?][data-organisation-id=?]',
                  project.id, organisations(:acme).id
  end

  # One control, always enabled, always submitting — the blank option is what "no project" posts.
  # A second hidden field used to sit in front of it for the disabled case; there is no disabled
  # case any more, and a duplicate param is how a clear silently becomes a no-op.
  test 'edit form posts project_id from one enabled select with a blank option' do
    get edit_card_path(@card)

    assert_response :success
    assert_select 'input[type=hidden][name="card[project_id]"]', count: 0
    assert_select 'select#card_project_id[disabled]', count: 0
    assert_select 'select#card_project_id option[value=""]', count: 1
  end

  test 'update refuses to remove the organisation from a card that has one' do
    project = Project.create!(name: 'Onboarding', organisation: organisations(:acme))
    @card.update!(project:)

    patch card_path(@card),
          params: { card: { title: @card.title, organisation_id: '', project_id: '' } }

    assert_response :unprocessable_entity
    assert_equal organisations(:acme).id, @card.reload.organisation_id
  end

  test 'update refuses to move a personal card into a shared organisation' do
    personal = Card.create!(title: 'No org', type: :feature, creator: users(:one))

    patch card_path(personal),
          params: { card: { title: personal.title,
                            organisation_id: organisations(:acme).id } }

    assert_response :unprocessable_entity
    assert_equal organisations(:personal_one).id, personal.reload.organisation_id
  end

  test 'the edit form does not offer to change the organisation' do
    get edit_card_path(@card)

    assert_response :success
    assert_select 'select#card_organisation_id[disabled]'
  end

  # The new form is the one place the organisation is still a choice, and it opens on the viewer's
  # own — a card nobody files anywhere is a personal card, not a guess at whichever org sorts first.
  test 'the new form opens on the personal organisation and lets it be changed' do
    get new_card_path

    assert_response :success
    assert_select 'select#card_organisation_id[disabled]', count: 0
    assert_select 'select#card_organisation_id option[selected][value=?]',
                  users(:one).personal_organisation.id
  end

  # A personal organisation has exactly one member, so nobody else reaches its cards — not even
  # by being named on one, which is why there is no "assigned outsider" case beside this.
  test 'show 404s for a card in somebody else personal organisation' do
    personal = Current.set(session: nil) do
      Card.create!(title: 'Someone else\'s note', type: :feature, creator: users(:two))
    end

    get card_path(personal)

    assert_response :not_found
  end

  test 'update can assign and unassign the card' do
    patch card_path(@card),
          params: { card: { title: @card.title, assignee_id: users(:two).id } }
    assert_equal users(:two), @card.reload.assignee

    patch card_path(@card), params: { card: { title: @card.title, assignee_id: '' } }
    assert_nil @card.reload.assignee
  end

  # Position is owned by the show page's affordances and the board, not the form. Keeping a lane
  # select here would let somebody post a lane without the pipeline that has to travel with it.
  test 'edit form renders no position control at all' do
    move_card(@card, 'plan', 'todo')

    get edit_card_path(@card)

    assert_response :success
    assert_no_match(/name="card\[state\]"/, response.body)
    assert_no_match(/name="card\[pipeline_id\]"/, response.body)
  end

  # `state` must stay out of BASELINE_ATTRIBUTES: the form never renders it, so a baseline for it
  # would make every Advance and Pause look unchanged and be dropped by FieldLevelWrites.
  test 'the edit form publishes no baseline for a field it does not render' do
    get edit_card_path(@card)

    assert_no_match(/card\[_baseline\]\[state\]/, response.body)
  end

  test 'update transitions the card when state changes' do
    assert_difference -> { @card.transitions.count }, 1 do
      patch card_path(@card),
            params: { card: { title: @card.title, **position_params(@card, 'dev', 'doing') } }
    end

    assert_redirected_to card_path(@card)
    assert_equal 'doing', @card.reload.current_state
    assert_equal({ 'actor_id' => users(:one).id }, @card.current_transition.metadata)
  end

  test 'update does not record a transition when the state is unchanged' do
    move_card(@card, 'dev', 'todo')

    assert_no_difference -> { @card.transitions.count } do
      patch card_path(@card),
            params: { card: { title: 'Renamed', state: @card.current_state } }
    end

    assert_equal 'Renamed', @card.reload.title
    assert_equal 'todo', @card.current_state
  end

  test 'update reports an incoherent position without persisting either change' do
    # A lane other than triage needs a pipeline, and the two always travel together. Posting one
    # without the other is the shape this rejects.
    assert_no_difference -> { @card.transitions.count } do
      patch card_path(@card), params: { card: { title: 'Renamed', state: 'doing' } }
    end

    assert_response :unprocessable_entity
    assert_equal 'triage', @card.reload.current_state
    assert_not_equal 'Renamed', @card.title
  end

  test 'update keeps the existing state when the model fails to save' do
    assert_no_difference -> { @card.transitions.count } do
      patch card_path(@card),
            params: { card: { title: '', **position_params(@card, 'plan', 'doing') } }
    end

    assert_response :unprocessable_entity
    assert_equal 'triage', @card.reload.current_state
  end

  test 'update accepts the kanban drag PATCH request shape (form-encoded XHR)' do
    # This is the exact request shape app/components/kanban/board/component.js
    # sends. If Rails ever changes its format negotiation here, the kanban
    # drag-and-drop UX breaks (406 / UnknownFormat) — this test fails first.
    move_card(@card, 'dev', 'todo')

    patch card_path(@card),
          params: { card: { **position_params(@card, 'dev', 'doing') } },
          headers: {
            'Accept' => 'text/html',
            'X-Requested-With' => 'XMLHttpRequest'
          }

    assert_response :redirect
    assert_equal 'doing', @card.reload.current_state
  end

  test 'update answers 204 with no body when X-Sync-Request is present' do
    move_card(@card, 'dev', 'todo')

    patch card_path(@card),
          params: { card: { **position_params(@card, 'dev', 'doing') } },
          headers: {
            'Accept' => 'text/html',
            'X-Requested-With' => 'XMLHttpRequest',
            'X-Sync-Request' => '1'
          }

    # Not a redirect. The client follows redirects, so a 303 here means every drag silently
    # downloads the whole cards#show page and discards it.
    assert_response :no_content
    assert_empty response.body
    assert_equal 'doing', @card.reload.current_state
  end

  test 'a failed sync write answers 422 with no body, so the client reverts' do
    bug = Card.create!(title: 'Crash', type: :bug, creator: users(:one),
                       organisation_id: organisations(:acme).id)

    patch card_path(bug),
          params: { card: { title: '' } },
          headers: { 'Accept' => 'text/html', 'X-Sync-Request' => '1' }

    assert_response :unprocessable_content
    assert_empty response.body
  end

  test 'a sync write carries no head id — the client learns it from the signal' do
    move_card(@card, 'dev', 'todo')

    patch card_path(@card),
          params: { card: { **position_params(@card, 'dev', 'doing') } },
          headers: { 'Accept' => 'text/html', 'X-Sync-Request' => '1' }

    # Adopting a head from a write response is the same "holding an id newer than my own DOM"
    # failure as adopting one from a signal. The only source is a rendered fragment.
    assert_nil response.headers['X-Sync-Heads']
    assert_nil response.headers['X-Sync-Head']
  end

  test 'a transition that becomes illegal between validation and save is a 422, not a 500' do
    move_card(@card, 'dev', 'todo')

    # The race Stateful cannot close on its own: it validates the move against the state it read at
    # validation time, then records it in `after_save` under a row lock that re-reads. Another
    # request landing in between can move the card somewhere the queued transition is no longer
    # legal from — into the terminal state, or onto a type whose graph does not contain it.
    #
    # Simulated at the only point that matters, the raise out of after_save. Doing it for real
    # would need a second connection, and the code under test cannot tell the difference.
    raiser = Module.new do
      def transition_to!(...)
        raise ModelConcerns::Stateful::InvalidTransition, 'someone got there first'
      end
    end
    Card.prepend(raiser)

    begin
      patch card_path(@card),
            params: { card: { **position_params(@card, 'dev', 'doing') } },
            headers: { 'Accept' => 'text/html', 'X-Sync-Request' => '1' }
    ensure
      raiser.module_eval { remove_method :transition_to! }
    end

    # Somebody got there first. Nothing is broken, so nothing should be a 500 — and the sync client
    # reverts on a 422 exactly as it does for any other rejected write.
    assert_response :unprocessable_content
    assert_equal 'todo', @card.reload.current_state, 'the rejected transition must not persist'
  end

  test 'the race rescue re-renders the form with a message on the HTML path' do
    move_card(@card, 'dev', 'todo')

    raiser = Module.new do
      def transition_to!(...)
        raise ModelConcerns::Stateful::InvalidTransition, 'someone got there first'
      end
    end
    Card.prepend(raiser)

    begin
      patch card_path(@card),
            params: { card: { title: @card.title, **position_params(@card, 'dev', 'doing') } }
    ensure
      raiser.module_eval { remove_method :transition_to! }
    end

    assert_response :unprocessable_content
    # Not a bare 422: the person editing gets told what happened.
    assert_match I18n.t('activerecord.errors.models.card.attributes.state.moved_by_someone_else'),
                 response.body
  end

  test 'show wraps the card in <sync-stream> on its own card stream' do
    get card_path(@card)

    assert_response :success
    assert_match(/<sync-stream[^>]+subscription="[^"]*Sync::CardChannel/, response.body)
    assert_match(/card_id[^"]*#{@card.id}/, response.body)

    heads = sync_stream_heads(response.body)
    # The card's own stream plus its organisation's — NOT the board's `cards:org:` collection
    # stream. A detail page on that would refetch for every card in the organisation, so one
    # person dragging would cost everyone else a request per drop.
    assert_equal [Sync::Streams.for_record(@card.id),
                  Sync::Streams.for_organisation(@card.organisation_id)], heads.keys
    assert_not_includes heads.keys, "cards:org:#{@card.organisation_id}"
  end

  test 'show with ?sync_fragment=1 returns the element alone, no layout' do
    get card_path(@card, sync_fragment: 1)

    assert_response :success
    assert_match(/\A\s*<sync-stream/, response.body)
    assert_match @card.title, response.body
    assert_no_match(/<html/, response.body)
    assert_no_match(/<site-header/, response.body)
  end

  test 'the sync-stream renders both status banners, preserved through a morph' do
    get cards_path(project_id: board_project.id, pipeline_id: board_pipeline('dev').id)

    assert_response :success
    # Rendered up front and switched by CSS, so reporting a problem never needs the element to
    # build DOM — which is when it is least able to.
    assert_match(/id="sync-status-offline"/, response.body)
    assert_match(/id="sync-status-gone"/, response.body)
    # Deliberately NOT preserved through a morph: being replaced is what keeps "last updated"
    # honest without a clock or a timer. A successful morph brings a fresh timestamp; while the
    # connection is down no fragment arrives, so the value stops moving on its own.
    assert_no_match(/id="sync-status-offline"[^>]+data-sync-preserve/, response.body)
    assert_match(/id="sync-status-offline".*?<time[^>]+datetime="/m, response.body)
  end

  test 'a viewer in two organisations is live to changes in both' do
    # The single-head version of this element would have left a two-org viewer watching one of them
    # and silently blind to the other — and silence is indistinguishable from "nothing happened".
    sign_in_as(users(:two)) # acme + globex

    get cards_path(project_id: board_project.id, pipeline_id: board_pipeline('dev').id)
    before = sync_stream_heads(response.body)

    acme = "cards:org:#{organisations(:acme).id}"
    globex = "cards:org:#{organisations(:globex).id}"
    assert_includes before.keys, acme
    assert_includes before.keys, globex

    Card.create!(title: 'Globex work', type: :feature, creator: users(:two),
                 organisation: organisations(:globex))

    get cards_path(project_id: board_project.id, pipeline_id: board_pipeline('dev').id)
    after = sync_stream_heads(response.body)

    assert_not_equal before[globex], after[globex], 'the globex head never moved'
    assert_equal before[acme], after[acme], 'a globex write must not move the acme head'
  end

  test 'index renders only the cards in the pipeline it is showing' do
    todo  = create_card_in('Dev todo card', 'dev', 'todo')
    doing = create_card_in('Dev doing card', 'dev', 'doing')
    done  = create_card_in('Dev done card', 'dev', 'done')
    plan  = create_card_in('Plan only', 'plan', 'todo')
    qa    = create_card_in('QA only', 'qa', 'todo')
    closed = create_card_in('Closed card', 'dev', 'todo')
    closed.close!(reason: :complete, by: users(:one))

    get cards_path(project_id: board_project.id, pipeline_id: board_pipeline('dev').id)

    assert_response :success
    assert_match todo.title,   response.body
    assert_match doing.title,  response.body
    assert_match done.title,   response.body
    assert_no_match(/#{Regexp.escape(plan.title)}/,   response.body)
    assert_no_match(/#{Regexp.escape(qa.title)}/,     response.body)
    assert_no_match(/#{Regexp.escape(closed.title)}/, response.body)
    assert_no_match(/#{Regexp.escape(@card.title)}/,  response.body) # @card is in triage
  end

  test 'index wraps the board in <sync-stream> carrying the heads it rendered from' do
    create_card_in('Live me', 'dev', 'todo')

    get cards_path(project_id: board_project.id, pipeline_id: board_pipeline('dev').id)

    assert_response :success
    assert_match(/<sync-stream[^>]+subscription="[^"]*Sync::BoardChannel/, response.body)

    heads = sync_stream_heads(response.body)
    expected = Sync::Streams.for_user(users(:one)) + [Sync::Streams.for_project(board_project.id)]
    assert_equal expected.sort, heads.keys.sort,
                 'the element must name every stream the board depends on, not just one'
  end

  test 'index with ?sync_fragment=1 returns the element alone, no layout' do
    create_card_in('Refetch me', 'dev', 'todo')

    get cards_path(project_id: board_project.id, pipeline_id: board_pipeline('dev').id,
                   sync_fragment: 1)

    assert_response :success
    assert_match(/\A\s*<sync-stream/, response.body)
    assert_match(/Refetch me/, response.body)
    # No document, no chrome. Shipping the header, the flash and every script tag on each update
    # would be waste the client immediately discards.
    assert_no_match(/<html/, response.body)
    assert_no_match(/<site-header/, response.body)
  end

  test 'the fragment shows the same cards as the full page, filtered the same way' do
    plan = create_card_in('Plan card', 'plan', 'todo')
    dev  = create_card_in('Dev card', 'dev', 'todo')

    get cards_path(project_id: board_project.id, pipeline_id: board_pipeline('plan').id,
                   sync_fragment: 1)

    assert_response :success
    assert_match plan.title, response.body
    assert_no_match(/#{Regexp.escape(dev.title)}/, response.body)
  end

  test 'the fragment stamps a head that moved after a write' do
    create_card_in('First', 'dev', 'todo')

    get cards_path(project_id: board_project.id, pipeline_id: board_pipeline('dev').id,
                   sync_fragment: 1)
    before = sync_stream_heads(response.body)

    create_card_in('Second', 'dev', 'todo')

    get cards_path(project_id: board_project.id, pipeline_id: board_pipeline('dev').id,
                   sync_fragment: 1)
    after = sync_stream_heads(response.body)

    stream = "cards:org:#{organisations(:acme).id}"
    # This is the whole contract in one assertion: a write moves the id, and the fragment the
    # client morphs in carries the new one. Equal ids here would mean a client refetches once and
    # then sits on a stale head forever.
    assert_not_equal before[stream], after[stream]
  end

  # --- soft locks -------------------------------------------------------------------------------

  test 'the edit form is wrapped in <sync-locks> naming the card' do
    get edit_card_path(@card)

    assert_response :success
    assert_match(/<sync-locks[^>]+card="#{@card.id}"/, response.body)
  end

  test 'the new form is not, because an unsaved card has nothing to lock' do
    get new_card_path

    assert_response :success
    assert_no_match(/<sync-locks/, response.body)
  end

  # --- ?project_id= scoping --------------------------------------------------------------------

  # A board is one project's workflow, so there is no set of columns an unscoped board could draw.
  # With more than one project and nothing remembered, it asks rather than guessing.
  test 'index without ?project_id renders the picker when it cannot tell which board' do
    Project.create!(name: 'Apollo', organisation: organisations(:acme))
    Project.create!(name: 'Gemini', organisation: organisations(:acme))

    get cards_path

    assert_response :success
    assert_match 'Which board?', response.body
  end

  test 'index goes straight through when the viewer has exactly one project' do
    apollo = Project.create!(name: 'Apollo', organisation: organisations(:acme))
    in_project('Scoped card', 'plan', 'todo', apollo)

    get cards_path

    assert_response :success
    assert_match 'Scoped card', response.body
  end

  test 'index remembers the last board and returns to it' do
    apollo = Project.create!(name: 'Apollo', organisation: organisations(:acme))
    Project.create!(name: 'Gemini', organisation: organisations(:acme))
    in_project('Scoped card', 'plan', 'todo', apollo)

    get cards_path(project_id: apollo.id)
    get cards_path

    assert_response :success
    assert_match 'Scoped card', response.body
  end

  test 'index honours ?project_id and renders only that project' do
    apollo = Project.create!(name: 'Apollo', organisation: organisations(:acme))
    in_project('Scoped card', 'plan', 'todo', apollo)
    create_card_in('Unscoped card', 'dev', 'todo')

    get cards_path(project_id: apollo.id)

    assert_response :success
    assert_match 'Scoped card', response.body
    assert_no_match(/Unscoped card/, response.body)
  end

  # Resolved against what the viewer can see rather than trusted, so a foreign id falls through to
  # the picker rather than confirming the project exists by scoping to it.
  test 'a project in an organisation the viewer is not in cannot scope the board' do
    theirs = Project.create!(name: 'Theirs', organisation: organisations(:globex))
    Project.create!(name: 'Apollo', organisation: organisations(:acme))
    Project.create!(name: 'Gemini', organisation: organisations(:acme))

    get cards_path(project_id: theirs.id)

    assert_response :success
    assert_match 'Which board?', response.body
    assert_no_match(/Theirs/, response.body)
  end

  # First run: nothing redirects a new account anywhere any more, so the picker's empty state is
  # where they land and it has to offer a way off it.
  test 'the picker offers a new account somewhere to go when it has no projects' do
    get cards_path

    assert_response :success
    assert_match 'You have no projects yet', response.body
    assert_select 'a[href=?]',
                  new_organisation_project_path(users(:one).personal_organisation),
                  text: 'Create your first project'
  end

  test 'an unknown project id falls through to the picker rather than 404ing' do
    Project.create!(name: 'Apollo', organisation: organisations(:acme))
    Project.create!(name: 'Gemini', organisation: organisations(:acme))

    get cards_path(project_id: SecureRandom.uuid)

    assert_response :success
    assert_match 'Which board?', response.body
  end

  test 'the picker offers every project in the viewer organisations, and marks the current one' do
    apollo = Project.create!(name: 'Apollo', organisation: organisations(:acme))
    Project.create!(name: 'Gemini', organisation: organisations(:acme))
    Project.create!(name: 'Theirs', organisation: organisations(:globex))

    get cards_path(project_id: apollo.id)

    assert_response :success
    assert_match 'Apollo', response.body
    assert_no_match(/Theirs/, response.body, 'the picker listed a project from another org')
    assert_match(%r{aria-current="page"[^>]*>Apollo</a>}, response.body,
                 'the scoped project is not marked as current')
  end

  test 'switching pipeline keeps the project, so the board does not widen behind you' do
    apollo = Project.create!(name: 'Apollo', organisation: organisations(:acme))

    get cards_path(project_id: apollo.id)

    assert_response :success
    assert_match(/href="[^"]*project_id=#{apollo.id}/, response.body,
                 'the qa link dropped the project filter')
  end

  test 'the project filter survives a sync refetch' do
    # The client refetches `location.href` with sync_fragment=1, so the filter rides along in the
    # query string. If it did not, every live update would silently widen the board back out to
    # every project — and only for people who left it open.
    apollo = Project.create!(name: 'Apollo', organisation: organisations(:acme))
    in_project('Scoped card', 'plan', 'todo', apollo)
    create_card_in('Unscoped card', 'dev', 'todo')

    get cards_path(project_id: apollo.id, sync_fragment: 1)

    assert_response :success
    assert_match 'Scoped card', response.body
    assert_no_match(/Unscoped card/, response.body)
    assert_match(/<sync-stream/, response.body)
  end

  test 'index honours ?pipeline_id and renders only the cards in that pipeline' do
    plan_todo = create_card_in('Plan todo', 'plan', 'todo')
    dev_todo  = create_card_in('Dev todo', 'dev', 'todo')

    get cards_path(project_id: board_project.id, pipeline_id: board_pipeline('plan').id)

    assert_response :success
    assert_match plan_todo.title, response.body
    assert_no_match(/#{Regexp.escape(dev_todo.title)}/, response.body)
  end

  test 'index honours a second ?pipeline_id and renders only the cards in it' do
    qa_doing  = create_card_in('QA doing', 'qa', 'doing')
    dev_doing = create_card_in('Dev doing', 'dev', 'doing')

    get cards_path(project_id: board_project.id, pipeline_id: board_pipeline('qa').id)

    assert_response :success
    assert_match qa_doing.title, response.body
    assert_no_match(/#{Regexp.escape(dev_doing.title)}/, response.body)
  end

  test 'index falls back to the first pipeline for an unknown pipeline_id' do
    plan_card = create_card_in('Plan fallback card', 'plan', 'todo')
    dev_card  = create_card_in('Dev no-show card', 'dev', 'todo')

    get cards_path(project_id: board_project.id, pipeline_id: SecureRandom.uuid)

    assert_response :success
    assert_match plan_card.title, response.body
    assert_no_match(/#{Regexp.escape(dev_card.title)}/, response.body)
  end

  # The streams have to be named before any data is read, so the resolution the board is about to
  # do has to happen early enough for the project's stream to be named too. A single-project viewer
  # arriving with no query string is the case that catches it: nothing in params, nothing in the
  # session, and the project only known once it has been resolved.
  test 'a bare board names the resolved project stream, not just the user streams' do
    apollo = Project.create!(name: 'Apollo', organisation: organisations(:acme))
    in_project('Scoped card', 'plan', 'todo', apollo)

    get cards_path

    assert_response :success
    heads = sync_stream_heads(response.body)
    assert_includes heads.keys, Sync::Streams.for_project(apollo.id),
                    'a pipeline rename would not reach this board'
  end

  test 'index does not include cards from organisations the user is not a member of' do
    other = Current.set(session: nil) do
      theirs = Project.create!(name: 'Theirs', organisation: organisations(:globex))
      card = Card.create!(title: 'Tenant two dev card', type: :feature, creator: users(:two),
                          organisation_id: organisations(:globex).id, project: theirs)
      card.update!(pipeline_id: theirs.pipelines.find_by!(name: 'dev').id, state: 'todo')
      card
    end

    get cards_path(project_id: board_project.id, pipeline_id: board_pipeline('dev').id)

    assert_response :success
    assert_no_match(/#{Regexp.escape(other.title)}/, response.body)
  end

  test 'index renders an empty board with response 200 when no cards match' do
    # @card from setup is in triage; no other cards exist.
    get cards_path(project_id: board_project.id, pipeline_id: board_pipeline('dev').id)

    assert_response :success
  end

  # The controller's half of the truncated column: 51 cards in the lane, a page of 50 out, and the
  # full 51 still reaching the view so it can say what it is not showing. How that reads —
  # "50 of 51" — is the module's, and is asserted there.
  test 'index pages a column at 50 cards and passes the untruncated total through' do
    51.times { |i| create_card_in("Filler #{i}", 'dev', 'todo') }

    get cards_path(project_id: board_project.id, pipeline_id: board_pipeline('dev').id)

    assert_response :success
    assert_select '#dropzone-todo article', count: 50

    todo = @controller.view_assigns['kanban_columns'].find { it.lane == 'todo' }

    assert_equal 50, todo.cards.size
    assert_equal 51, todo.total
  end

  test 'index orders cards within a column by created_at DESC' do
    older = Card.create!(title: 'Older dev card', type: :feature, creator: users(:one),
                         organisation_id: organisations(:acme).id, project: board_project)
    # update_columns intentionally skips callbacks/validations to backdate created_at
    # without re-running save logic.
    older.update_columns(created_at: 2.minutes.ago, updated_at: 2.minutes.ago) # rubocop:disable Rails/SkipsModelValidations
    move_card(older, 'dev', 'todo')

    newer = create_card_in('Newer dev card', 'dev', 'todo')

    get cards_path(project_id: board_project.id, pipeline_id: board_pipeline('dev').id)

    assert_response :success
    older_pos = response.body.index(older.title)
    newer_pos = response.body.index(newer.title)
    assert_not_nil older_pos, 'older card should be rendered'
    assert_not_nil newer_pos, 'newer card should be rendered'
    assert_operator newer_pos, :<, older_pos,
                    'newer card should appear before older card (created_at DESC)'
  end

  test 'index renders a pipeline whose name contains a colon' do
    staging = create_card_in('Staging card', 'deploy:staging', 'todo')
    dev     = create_card_in('Dev only', 'dev', 'todo')

    get cards_path(project_id: board_project.id, pipeline_id: board_pipeline('deploy:staging').id)

    assert_response :success
    assert_match staging.title, response.body
    assert_no_match(/#{Regexp.escape(dev.title)}/, response.body)
  end

  test 'index renders the last pipeline in the sequence' do
    prod = create_card_in('Prod card', 'deploy:production', 'todo')
    dev  = create_card_in('Dev only', 'dev', 'todo')

    get cards_path(project_id: board_project.id,
                   pipeline_id: board_pipeline('deploy:production').id)

    assert_response :success
    assert_match prod.title, response.body
    assert_no_match(/#{Regexp.escape(dev.title)}/, response.body)
  end

  # Type used to pick the workflow, so a bug could never reach a planning state. Pipelines are a
  # property of the project now, and every card in it can enter any of them.
  test 'card type no longer restricts which pipelines a card may enter' do
    bug = create_bug
    plan = Pipeline.system.find_by!(name: 'plan')

    bug.update!(pipeline_id: plan.id, state: 'todo')

    assert_equal 'plan', bug.reload.pipeline.name
  end

  # Closure is reversible and orthogonal to position, so the show page swaps Close for Reopen
  # rather than hiding the control.
  test 'a closed card offers a Reopen control instead of Close' do
    @card.close!(reason: :complete, by: users(:one))

    get card_path(@card)

    assert_response :success
    assert_match(/Reopen/, response.body)
    assert_no_match(/>Close</, response.body)
  end

  # The reason and the closer used to live only in a tooltip, out of reach of touch and keyboard.
  test 'a closed card says on the page why and by whom it was closed' do
    @card.close!(reason: :unplanned, by: users(:one))

    get card_path(@card)

    assert_response :success
    assert_match(/Closed as unplanned by (you|#{Regexp.escape(users(:one).email_address)})/,
                 response.body)
  end

  # The notice after a move, close or reopen says what happened, not "successfully updated".
  test 'moving a card says where it went' do
    move_card(@card, 'dev', 'todo')

    patch card_path(@card), params: { card: position_params(@card, 'dev', 'doing') }

    assert_redirected_to card_path(@card)
    assert_equal I18n.t('flash.cards.moved', position: 'dev · doing'), flash[:notice]
  end

  test 'pausing a card says so' do
    move_card(@card, 'dev', 'doing')

    patch card_path(@card), params: { card: position_params(@card, 'dev', 'paused') }

    assert_equal I18n.t('flash.cards.paused', position: 'dev · paused'), flash[:notice]
  end

  test 'closing and reopening a card say so' do
    patch card_path(@card), params: { card: { closed_reason: 'complete' } }

    assert_equal I18n.t('flash.cards.closed', reason: 'complete'), flash[:notice]

    patch card_path(@card), params: { card: { closed_reason: '' } }

    assert_equal I18n.t('flash.cards.reopened'), flash[:notice]
  end

  test 'an ordinary edit keeps the generic notice' do
    patch card_path(@card), params: { card: { title: 'Renamed' } }

    assert_equal I18n.t('flash.actions.update.notice', resource_name: 'Card'), flash[:notice]
  end

  test 'a sync write leaves no notice behind for the next page' do
    move_card(@card, 'dev', 'todo')

    patch card_path(@card), params: { card: position_params(@card, 'dev', 'doing') },
                            headers: { 'X-Sync-Request' => '1' }

    assert_response :no_content
    assert_nil flash[:notice]
  end

  test 'activity rows say what each move was' do
    move_card(@card, 'dev', 'doing')
    move_card(@card, 'dev', 'paused')
    move_card(@card, 'dev', 'doing')

    get card_path(@card)

    assert_match(/Paused in/, response.body)
    assert_match(/Resumed in/, response.body)
    assert_match(/Moved to/, response.body)
  end

  test 'a card done in the last pipeline offers to close it as complete' do
    move_card(@card, Pipeline.system.in_order.last.name, 'done')

    get card_path(@card)

    assert_match(/Close as complete/, response.body)
    assert_match(/name="card\[closed_reason\]" value="complete"/, response.body)
  end

  test 'the close-as-complete offer is absent anywhere short of the end' do
    move_card(@card, 'dev', 'done')

    get card_path(@card)

    assert_no_match(/Close as complete/, response.body)
  end

  test 'a card with no description links to adding one' do
    @card.update!(description: '')

    get card_path(@card)

    link = %(<a href="#{edit_card_path(@card)}">Add one</a>)
    assert_includes response.body, "No description yet. #{link}"
  end

  test 'show renders the Advance control targeting the recommended next state' do
    move_card(@card, 'dev', 'todo')

    get card_path(@card)

    assert_response :success
    assert_match(/name="card\[state\]"[^>]+value="doing"/, response.body)
    assert_match(/Advance/, response.body)
  end

  test 'show omits the Advance control at the terminal state' do
    move_card(@card, 'deploy:production', 'done')

    get card_path(@card)

    assert_response :success
    assert_no_match(/Advance/, response.body)
  end

  test 'the Advance control PATCHes the card to its recommended next state' do
    move_card(@card, 'dev', 'todo')

    patch card_path(@card), params: { card: { state: @card.recommended_next_position.lane } }

    assert_redirected_to card_path(@card)
    assert_equal 'doing', @card.reload.current_state
  end

  test 'show renders a Pause control from a :doing lane' do
    move_card(@card, 'dev', 'doing')

    get card_path(@card)

    assert_response :success
    assert_match(/name="card\[state\]"[^>]+value="paused"/, response.body)
    assert_match(/Pause/, response.body)
  end

  test 'show omits the Pause control outside a :doing lane' do
    move_card(@card, 'dev', 'todo')

    get card_path(@card)

    assert_response :success
    assert_no_match(/Pause/, response.body)
  end

  test 'the Pause control PATCHes the card to the paused lane of its pipeline' do
    move_card(@card, 'dev', 'doing')

    patch card_path(@card), params: { card: { **position_params(@card, 'dev', 'paused') } }

    assert_redirected_to card_path(@card)
    assert_equal 'paused', @card.reload.current_state
  end

  private

    # Pulls the heads map back off the rendered element, the same way the client does.
    def sync_stream_heads(body)
      attribute = body[/<sync-stream[^>]+heads="([^"]*)"/, 1]
      JSON.parse(CGI.unescapeHTML(attribute.to_s))
    end

    # A board shows one project's workflow, so every card that is expected to appear on one has
    # to live in a project. This is the default board project for tests that do not care which.
    def board_project
      @board_project ||= Project.create!(name: 'Board', organisation: organisations(:acme))
    end

    def board_pipeline(name) = board_project.pipelines.find_by!(name:)

    def in_project(title, pipeline_name, lane, project)
      card = Card.create!(title: title, type: :feature, creator: users(:one),
                          organisation_id: project.organisation_id, project: project)
      move_card(card, pipeline_name, lane)
    end

    def create_card_in(title, pipeline_name, lane)
      in_project(title, pipeline_name, lane, board_project)
    end

    def create_bug
      Card.create!(title: 'Bug', type: :bug, creator: users(:one),
                   organisation_id: organisations(:acme).id)
    end
end
