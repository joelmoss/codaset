# frozen_string_literal: true

require 'test_helper'

class CardsControllerTest < ActionDispatch::IntegrationTest
  setup do
    sign_in_as(users(:one))
    @card = Card.create!(title: 'Plan onboarding', type: :feature, creator: users(:one),
                         organisation_id: organisations(:acme).id)
  end

  test 'board drops persist order within a column and between columns' do
    project = Project.create!(name: 'Ordered board', organisation: organisations(:acme))
    @card.update!(project:)
    @card.update!(state: todo.id)
    others = %w[First Last].map do |title|
      card = Card.create!(title:, type: :feature, creator: users(:one), project:,
                          organisation: organisations(:acme))
      card.update!(state: doing.id)
      card
    end
    first, last = others
    first.update!(board_position: 1)
    last.update!(board_position: 2)

    patch card_path(@card), params: { card: { state: doing.id }, before_card_id: last.id },
                            headers: { 'X-Sync-Request' => '1', 'Accept' => 'text/html' }
    assert_response :no_content
    assert_equal doing.id, @card.reload.current_state
    assert_equal [first.id, @card.id, last.id],
                 Card.where(id: [@card.id, *others.map(&:id)]).in_board_order.pluck(:id)

    transitions = @card.transitions.count
    patch card_path(@card), params: { card: { state: doing.id }, before_card_id: first.id },
                            headers: { 'X-Sync-Request' => '1', 'Accept' => 'text/html' }
    assert_response :no_content
    assert_equal transitions, @card.transitions.count
    get cards_path(project_id: project.id)
    assert_select "#dropzone-#{doing.id} article", count: 3 do |cards|
      assert_equal([@card.id, first.id, last.id], cards.pluck('data-card-id'))
    end

    patch card_path(@card), params: { card: { state: doing.id }, before_card_id: '' },
                            headers: { 'X-Sync-Request' => '1', 'Accept' => 'text/html' }
    assert_response :no_content
    assert_equal [first.id, last.id, @card.id],
                 Card.where(id: [@card.id, *others.map(&:id)]).in_board_order.pluck(:id)
  end

  test 'board rejects a destination anchor in a different column atomically' do
    project = Project.create!(name: 'Stale anchor', organisation: organisations(:acme))
    @card.update!(project:)
    @card.update!(state: todo.id)
    patch card_path(@card), params: { card: { state: doing.id }, before_card_id: @card.id },
                            headers: { 'X-Sync-Request' => '1', 'Accept' => 'text/html' }
    assert_response :unprocessable_content
    assert_equal todo.id, @card.reload.current_state
    assert_equal 0, @card.board_position
  end

  test 'dropping after the last visible card keeps a same-column move visible' do
    project = Project.create!(name: 'Long column', organisation: organisations(:acme))
    @card.update!(project:)
    @card.update!(state: todo.id)
    cards = Array.new(51) do |index|
      Card.create!(title: "Card #{index}", type: :feature, creator: users(:one), project:,
                   organisation: organisations(:acme), state: doing.id, board_position: index + 1)
    end
    moving = cards.first
    last_visible = cards[CardsController::PER_COLUMN_LIMIT - 1]

    patch card_path(moving),
          params: { card: { state: doing.id }, before_card_id: '', after_card_id: last_visible.id },
          headers: { 'X-Sync-Request' => '1', 'Accept' => 'text/html' }

    assert_response :no_content
    assert_equal 50, moving.reload.board_position
    assert_equal 51, cards.last.reload.board_position
    get cards_path(project_id: project.id)
    assert_select "#dropzone-#{doing.id} article", count: 50 do |rendered|
      assert_equal moving.id, rendered.last['data-card-id']
    end
  end

  test 'cross-column after-anchor inserts before hidden cards and rejects stale anchors' do
    project = Project.create!(name: 'After anchor', organisation: organisations(:acme))
    @card.update!(project:)
    @card.update!(state: todo.id)
    anchor = Card.create!(title: 'Anchor', type: :feature, creator: users(:one), project:,
                          organisation: organisations(:acme), state: doing.id, board_position: 1)
    successor = Card.create!(title: 'Successor', type: :feature, creator: users(:one), project:,
                             organisation: organisations(:acme), state: doing.id, board_position: 2)
    patch card_path(@card), params: { card: { state: doing.id }, after_card_id: anchor.id },
                            headers: { 'X-Sync-Request' => '1', 'Accept' => 'text/html' }
    assert_response :no_content
    assert_equal doing.id, @card.reload.current_state
    assert_equal [anchor.id, @card.id, successor.id],
                 project.cards.where(id: [anchor.id, @card.id, successor.id])
                        .in_board_order.pluck(:id)

    anchor.update!(state: done.id)
    patch card_path(@card), params: { card: { state: todo.id }, after_card_id: anchor.id },
                            headers: { 'X-Sync-Request' => '1', 'Accept' => 'text/html' }
    assert_response :unprocessable_content
    assert_equal doing.id, @card.reload.current_state
    assert_equal 2, @card.board_position

    patch card_path(@card),
          params: { card: { state: done.id }, before_card_id: anchor.id, after_card_id: anchor.id },
          headers: { 'X-Sync-Request' => '1', 'Accept' => 'text/html' }
    assert_response :unprocessable_content
    assert_equal doing.id, @card.reload.current_state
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

  # Position is owned by the show page's affordances and the board, not the form.
  test 'edit form renders no status control at all' do
    @card.update!(state: todo.id)

    get edit_card_path(@card)

    assert_response :success
    assert_no_match(/name="card\[state\]"/, response.body)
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
            params: { card: { title: @card.title, state: doing.id } }
    end

    assert_redirected_to card_path(@card)
    assert_equal doing.id, @card.reload.current_state
    assert_equal({ 'actor_id' => users(:one).id }, @card.current_transition.metadata)
  end

  test 'update does not record a transition when the state is unchanged' do
    @card.update!(state: todo.id)

    assert_no_difference -> { @card.transitions.count } do
      patch card_path(@card),
            params: { card: { title: 'Renamed', state: @card.current_state } }
    end

    assert_equal 'Renamed', @card.reload.title
    assert_equal todo.id, @card.current_state
  end

  test 'update refuses a status from another workflow without persisting either change' do
    assert_no_difference -> { @card.transitions.count } do
      patch card_path(@card),
            params: { card: { title: 'Renamed', state: statuses(:globex_done).id } }
    end

    assert_response :unprocessable_entity
    assert_equal triage.id, @card.reload.current_state
    assert_not_equal 'Renamed', @card.title
  end

  test 'update keeps the existing state when the model fails to save' do
    assert_no_difference -> { @card.transitions.count } do
      patch card_path(@card),
            params: { card: { title: '', state: doing.id } }
    end

    assert_response :unprocessable_entity
    assert_equal triage.id, @card.reload.current_state
  end

  test 'update accepts the kanban drag PATCH request shape (form-encoded XHR)' do
    # This is the exact request shape app/components/kanban/board/component.js
    # sends. If Rails ever changes its format negotiation here, the kanban
    # drag-and-drop UX breaks (406 / UnknownFormat) — this test fails first.
    @card.update!(state: todo.id)

    patch card_path(@card),
          params: { card: { state: doing.id } },
          headers: {
            'Accept' => 'text/html',
            'X-Requested-With' => 'XMLHttpRequest'
          }

    assert_response :redirect
    assert_equal doing.id, @card.reload.current_state
  end

  test 'update answers 204 with no body when X-Sync-Request is present' do
    @card.update!(state: todo.id)

    patch card_path(@card),
          params: { card: { state: doing.id } },
          headers: {
            'Accept' => 'text/html',
            'X-Requested-With' => 'XMLHttpRequest',
            'X-Sync-Request' => '1'
          }

    # Not a redirect. The client follows redirects, so a 303 here means every drag silently
    # downloads the whole cards#show page and discards it.
    assert_response :no_content
    assert_empty response.body
    assert_equal doing.id, @card.reload.current_state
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
    @card.update!(state: todo.id)

    patch card_path(@card),
          params: { card: { state: doing.id } },
          headers: { 'Accept' => 'text/html', 'X-Sync-Request' => '1' }

    # Adopting a head from a write response is the same "holding an id newer than my own DOM"
    # failure as adopting one from a signal. The only source is a rendered fragment.
    assert_nil response.headers['X-Sync-Heads']
    assert_nil response.headers['X-Sync-Head']
  end

  test 'a transition that becomes illegal between validation and save is a 422, not a 500' do
    @card.update!(state: todo.id)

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
            params: { card: { state: doing.id } },
            headers: { 'Accept' => 'text/html', 'X-Sync-Request' => '1' }
    ensure
      raiser.module_eval { remove_method :transition_to! }
    end

    # Somebody got there first. Nothing is broken, so nothing should be a 500 — and the sync client
    # reverts on a 422 exactly as it does for any other rejected write.
    assert_response :unprocessable_content
    assert_equal todo.id, @card.reload.current_state, 'the rejected transition must not persist'
  end

  test 'the race rescue re-renders the form with a message on the HTML path' do
    @card.update!(state: todo.id)

    raiser = Module.new do
      def transition_to!(...)
        raise ModelConcerns::Stateful::InvalidTransition, 'someone got there first'
      end
    end
    Card.prepend(raiser)

    begin
      patch card_path(@card),
            params: { card: { title: @card.title, state: doing.id } }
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
    get cards_path(project_id: board_project.id)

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

    get cards_path(project_id: board_project.id)
    before = sync_stream_heads(response.body)

    acme = "cards:org:#{organisations(:acme).id}"
    globex = "cards:org:#{organisations(:globex).id}"
    assert_includes before.keys, acme
    assert_includes before.keys, globex

    Card.create!(title: 'Globex work', type: :feature, creator: users(:two),
                 organisation: organisations(:globex))

    get cards_path(project_id: board_project.id)
    after = sync_stream_heads(response.body)

    assert_not_equal before[globex], after[globex], 'the globex head never moved'
    assert_equal before[acme], after[acme], 'a globex write must not move the acme head'
  end

  test 'index renders one column per status of the project workflow, in board order' do
    get cards_path(project_id: board_project.id)

    assert_response :success
    ids = workflows(:acme_delivery).statuses.in_board_order.map { "column-#{it.id}" }
    assert_equal ids, css_select('kanban-column').pluck('id')
    assert_select 'h1', text: "#{board_project.name} — #{workflows(:acme_delivery).name}"
  end

  test 'index renders the open cards of its project, each in its status column' do
    waiting = create_card_in('Waiting card', on_hold)
    working = create_card_in('Working card', doing)
    closed = create_card_in('Closed card', todo)
    closed.close!(outcome: outcomes(:acme_shipped), by: users(:one))
    elsewhere = in_project('Elsewhere', todo, Project.create!(name: 'Other',
                                                              organisation: organisations(:acme)))

    get cards_path(project_id: board_project.id)

    assert_response :success
    assert_select "#dropzone-#{on_hold.id} article", text: waiting.title
    assert_select "#dropzone-#{doing.id} article", text: working.title
    assert_no_match(/#{Regexp.escape(closed.title)}/, response.body)
    assert_no_match(/#{Regexp.escape(elsewhere.title)}/, response.body)
    assert_no_match(/#{Regexp.escape(@card.title)}/, response.body) # @card has no project
  end

  test 'a status archived since is no longer a column' do
    on_hold.update!(archived_at: Time.current)

    get cards_path(project_id: board_project.id)

    assert_select "#column-#{on_hold.id}", count: 0
  end

  test 'index wraps the board in <sync-stream> carrying the heads it rendered from' do
    create_card_in('Live me', todo)

    get cards_path(project_id: board_project.id)

    assert_response :success
    assert_match(/<sync-stream[^>]+subscription="[^"]*Sync::BoardChannel/, response.body)

    heads = sync_stream_heads(response.body)
    expected = Sync::Streams.for_user(users(:one)) + [Sync::Streams.for_project(board_project.id)]
    assert_equal expected.sort, heads.keys.sort,
                 'the element must name every stream the board depends on, not just one'
  end

  test 'index with ?sync_fragment=1 returns the element alone, no layout' do
    create_card_in('Refetch me', todo)

    get cards_path(project_id: board_project.id, sync_fragment: 1)

    assert_response :success
    assert_match(/\A\s*<sync-stream/, response.body)
    assert_match(/Refetch me/, response.body)
    # No document, no chrome. Shipping the header, the flash and every script tag on each update
    # would be waste the client immediately discards.
    assert_no_match(/<html/, response.body)
    assert_no_match(/<site-header/, response.body)
  end

  test 'the fragment shows the same cards as the full page, filtered the same way' do
    mine = create_card_in('Board card', todo)
    other = in_project('Other card', todo, Project.create!(name: 'Other',
                                                           organisation: organisations(:acme)))

    get cards_path(project_id: board_project.id, sync_fragment: 1)

    assert_response :success
    assert_match mine.title, response.body
    assert_no_match(/#{Regexp.escape(other.title)}/, response.body)
  end

  test 'the fragment stamps a head that moved after a write' do
    create_card_in('First', todo)

    get cards_path(project_id: board_project.id, sync_fragment: 1)
    before = sync_stream_heads(response.body)

    create_card_in('Second', todo)

    get cards_path(project_id: board_project.id, sync_fragment: 1)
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
    in_project('Scoped card', todo, apollo)

    get cards_path

    assert_response :success
    assert_match 'Scoped card', response.body
  end

  test 'index remembers the last board and returns to it' do
    apollo = Project.create!(name: 'Apollo', organisation: organisations(:acme))
    Project.create!(name: 'Gemini', organisation: organisations(:acme))
    in_project('Scoped card', todo, apollo)

    get cards_path(project_id: apollo.id)
    get cards_path

    assert_response :success
    assert_match 'Scoped card', response.body
  end

  test 'index honours ?project_id and renders only that project' do
    apollo = Project.create!(name: 'Apollo', organisation: organisations(:acme))
    in_project('Scoped card', todo, apollo)
    create_card_in('Unscoped card', todo)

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

  test 'the project filter survives a sync refetch' do
    # The client refetches `location.href` with sync_fragment=1, so the filter rides along in the
    # query string. If it did not, every live update would silently widen the board back out to
    # every project — and only for people who left it open.
    apollo = Project.create!(name: 'Apollo', organisation: organisations(:acme))
    in_project('Scoped card', todo, apollo)
    create_card_in('Unscoped card', todo)

    get cards_path(project_id: apollo.id, sync_fragment: 1)

    assert_response :success
    assert_match 'Scoped card', response.body
    assert_no_match(/Unscoped card/, response.body)
    assert_match(/<sync-stream/, response.body)
  end

  # The streams have to be named before any data is read, so the resolution the board is about to
  # do has to happen early enough for the project's stream to be named too. A single-project viewer
  # arriving with no query string is the case that catches it: nothing in params, nothing in the
  # session, and the project only known once it has been resolved.
  test 'a bare board names the resolved project stream, not just the user streams' do
    apollo = Project.create!(name: 'Apollo', organisation: organisations(:acme))
    in_project('Scoped card', todo, apollo)

    get cards_path

    assert_response :success
    heads = sync_stream_heads(response.body)
    assert_includes heads.keys, Sync::Streams.for_project(apollo.id),
                    'a project rename would not reach this board'
  end

  test 'index does not include cards from organisations the user is not a member of' do
    other = Current.set(session: nil) do
      theirs = Project.create!(name: 'Theirs', organisation: organisations(:globex))
      Card.create!(title: 'Tenant two card', type: :feature, creator: users(:two),
                   organisation_id: organisations(:globex).id, project: theirs)
    end

    get cards_path(project_id: board_project.id)

    assert_response :success
    assert_no_match(/#{Regexp.escape(other.title)}/, response.body)
  end

  test 'index renders an empty board with response 200 when no cards match' do
    # @card from setup has no project; no other cards exist.
    get cards_path(project_id: board_project.id)

    assert_response :success
  end

  # The controller's half of the truncated column: 51 cards in a status, a page of 50 out, and the
  # full 51 still reaching the view so it can say what it is not showing. How that reads —
  # "50 of 51" — is the module's, and is asserted there.
  test 'index pages a column at 50 cards and passes the untruncated total through' do
    51.times { |i| create_card_in("Filler #{i}", todo) }

    get cards_path(project_id: board_project.id)

    assert_response :success
    assert_select "#dropzone-#{todo.id} article", count: 50

    column = @controller.view_assigns['kanban_columns'].find { it.status == todo }

    assert_equal 50, column.cards.size
    assert_equal 51, column.total
  end

  test 'index orders cards within a column by created_at DESC' do
    older = Card.create!(title: 'Older dev card', type: :feature, creator: users(:one),
                         organisation_id: organisations(:acme).id, project: board_project)
    # update_columns intentionally skips callbacks/validations to backdate created_at
    # without re-running save logic.
    older.update_columns(created_at: 2.minutes.ago, updated_at: 2.minutes.ago) # rubocop:disable Rails/SkipsModelValidations
    older.update!(state: todo.id)

    newer = create_card_in('Newer dev card', todo)

    get cards_path(project_id: board_project.id)

    assert_response :success
    older_pos = response.body.index(older.title)
    newer_pos = response.body.index(newer.title)
    assert_not_nil older_pos, 'older card should be rendered'
    assert_not_nil newer_pos, 'newer card should be rendered'
    assert_operator newer_pos, :<, older_pos,
                    'newer card should appear before older card (created_at DESC)'
  end

  # Closure is reversible and orthogonal to position, so the show page swaps Close for Reopen
  # rather than hiding the control.
  test 'a closed card offers a Reopen control instead of Close' do
    @card.close!(outcome: outcomes(:acme_shipped), by: users(:one))

    get card_path(@card)

    assert_response :success
    assert_match(/Reopen/, response.body)
    assert_no_match(/>Close</, response.body)
  end

  test 'the close control offers the outcomes of the card workflow' do
    get card_path(@card)

    assert_select 'select[name="card[outcome_id]"] option' do |options|
      assert_equal ['Shipped', "Won't do", 'Duplicate'], options.map(&:text)
      assert_equal outcomes(:acme_shipped).id, options.find { it['selected'] }['value']
    end
  end

  # The outcome and the closer used to live only in a tooltip, out of reach of touch and keyboard.
  test 'a closed card says on the page why and by whom it was closed, and keeps its status' do
    @card.update!(state: doing.id)
    @card.close!(outcome: outcomes(:acme_wont_do), by: users(:one))

    get card_path(@card)

    assert_response :success
    assert_match(/Closed as Won(&#39;|')t do by (you|#{Regexp.escape(users(:one).email_address)})/,
                 response.body)
    assert_match(/Plan · Doing/, response.body)
  end

  # The notice after a move, close or reopen says what happened, not "successfully updated".
  test 'moving a card says where it went' do
    @card.update!(state: todo.id)

    patch card_path(@card), params: { card: { state: doing.id } }

    assert_redirected_to card_path(@card)
    assert_equal I18n.t('flash.cards.moved', status: 'Plan · Doing'), flash[:notice]
  end

  test 'closing and reopening a card say so, and reopening changes nothing else' do
    @card.update!(state: doing.id)

    patch card_path(@card), params: { card: { outcome_id: outcomes(:acme_duplicate).id } }

    assert_equal I18n.t('flash.cards.closed', outcome: 'Duplicate'), flash[:notice]
    assert_predicate @card.reload, :closed?

    assert_no_difference -> { @card.transitions.count } do
      patch card_path(@card), params: { card: { outcome_id: '' } }
    end

    assert_equal I18n.t('flash.cards.reopened'), flash[:notice]
    assert_not_predicate @card.reload, :closed?
    assert_equal doing, @card.status
  end

  test 'an outcome from another workflow is refused' do
    patch card_path(@card), params: { card: { outcome_id: outcomes(:globex_shipped).id } }

    assert_response :unprocessable_content
    assert_not_predicate @card.reload, :closed?
  end

  test 'an ordinary edit keeps the generic notice' do
    patch card_path(@card), params: { card: { title: 'Renamed' } }

    assert_equal I18n.t('flash.actions.update.notice', resource_name: 'Card'), flash[:notice]
  end

  test 'a sync write leaves no notice behind for the next page' do
    @card.update!(state: todo.id)

    patch card_path(@card), params: { card: { state: doing.id } },
                            headers: { 'X-Sync-Request' => '1' }

    assert_response :no_content
    assert_nil flash[:notice]
  end

  test 'activity rows say what each move was, naming each status' do
    @card.update!(state: doing.id)
    @card.update!(state: on_hold.id)
    @card.update!(state: doing.id)

    get card_path(@card)

    assert_select 'ol li', count: 4
    assert_match(/Created in/, response.body)
    assert_match(/Paused in/, response.body)
    assert_match(/Resumed in/, response.body)
    assert_match(/Moved to/, response.body)
  end

  test 'history still names a status after it is archived' do
    @card.update!(state: doing.id)
    @card.update!(state: todo.id)
    doing.update!(archived_at: Time.current)

    get card_path(@card)

    assert_match(/Plan · Doing/, response.body)
  end

  test 'a card at the end of its workflow offers to close it with a successful outcome' do
    @card.update!(state: statuses(:acme_build_done).id)

    get card_path(@card)

    assert_match(/Close as Shipped/, response.body)
    assert_match(/name="card\[outcome_id\]" value="#{outcomes(:acme_shipped).id}"/, response.body)
  end

  test 'the close offer is absent anywhere short of the end' do
    @card.update!(state: done.id)

    get card_path(@card)

    assert_no_match(/Close as Shipped/, response.body)
  end

  test 'a card with no description links to adding one' do
    @card.update!(description: '')

    get card_path(@card)

    link = %(<a href="#{edit_card_path(@card)}">Add one</a>)
    assert_includes response.body, "No description yet. #{link}"
  end

  test 'show renders the Advance control targeting the next status' do
    @card.update!(state: todo.id)

    get card_path(@card)

    assert_response :success
    assert_match(/name="card\[state\]"[^>]+value="#{doing.id}"/, response.body)
    assert_match(/Advance → Plan · Doing/, response.body)
  end

  test 'show omits the Advance control at the end of the workflow' do
    @card.update!(state: statuses(:acme_build_done).id)

    get card_path(@card)

    assert_response :success
    assert_no_match(/Advance/, response.body)
  end

  test 'show renders a Pause control for an In progress card' do
    @card.update!(state: doing.id)

    get card_path(@card)

    assert_response :success
    assert_match(/name="card\[state\]"[^>]+value="#{on_hold.id}"/, response.body)
    assert_match(/Pause/, response.body)
  end

  test 'show omits the Pause control for a card that is not In progress' do
    @card.update!(state: todo.id)

    get card_path(@card)

    assert_response :success
    assert_no_match(/Pause/, response.body)
  end

  test 'a paused card offers to resume to where it was paused from' do
    @card.update!(state: doing.id)
    @card.update!(state: on_hold.id)

    get card_path(@card)

    assert_match(/name="card\[state\]"[^>]+value="#{doing.id}"/, response.body)
    assert_match(/Resume → Plan · Doing/, response.body)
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

    def in_project(title, status, project)
      Card.create!(title: title, type: :feature, creator: users(:one),
                   organisation_id: project.organisation_id, project: project, state: status.id)
    end

    def create_card_in(title, status)
      in_project(title, status, board_project)
    end

    # Acme's workflow, which every board project in these tests uses: staged, with a Triage and a
    # Waiting status. See test/fixtures/statuses.yml.
    def triage = statuses(:acme_triage)
    def todo = statuses(:acme_plan_todo)
    def doing = statuses(:acme_plan_doing)
    def done = statuses(:acme_plan_done)
    def on_hold = statuses(:acme_on_hold)
end
