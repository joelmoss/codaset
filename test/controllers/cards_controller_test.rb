# frozen_string_literal: true

require 'test_helper'

class CardsControllerTest < ActionDispatch::IntegrationTest
  setup do
    sign_in_as(users(:one))
    @card = Card.create!(title: 'Plan onboarding', type: :feature, creator: users(:one),
                         organisation_id: organisations(:acme).id)
  end

  test 'create accepts an assignee' do
    post cards_path,
         params: { card: { title: 'Wire payments', type: 'feature',
                           assignee_id: users(:two).id,
                           organisation_id: organisations(:acme).id } }

    card = Card.find_by!(title: 'Wire payments')
    assert_equal users(:two), card.assignee
  end

  test 'create says so when the card lands past its status card limit' do
    entry = @card.status
    entry.update!(card_limit: 1, card_limit_blocks: true)

    post cards_path, params: { card: { title: 'One too many', type: 'feature',
                                       organisation_id: organisations(:acme).id } }

    assert Card.exists?(title: 'One too many')
    assert_includes flash[:notice],
                    I18n.t('commands.warnings.over_limit', status: entry.name, limit: 1)
  end

  test 'create says why when the status the card would enter was deleted meanwhile' do
    entry = @card.status
    delete = lambda do
      Workflows::DeleteStatus.call(workflow: entry.workflow, actor: organisations(:acme).creator,
                                   status_id: entry.id,
                                   destination_id: entry.workflow.statuses.where.not(id: entry.id)
                                                        .first.id)
    end

    # Once the card has worked out where it starts, as its creation's first lock is granted.
    interleaving(Workflow, delete) do
      post cards_path, params: { card: { title: 'Too late', type: 'feature',
                                         organisation_id: organisations(:acme).id } }
    end

    assert_response :unprocessable_entity
    assert_not Card.exists?(title: 'Too late')
    assert_includes response.body,
                    I18n.t('activerecord.errors.models.card.attributes.base.workflow_changed')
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

  test 'create takes the place the form posts, a project or none' do
    acme = organisations(:acme)
    project = Project.create!(name: 'Onboarding', organisation: acme)

    { "#{acme.id}:#{project.id}" => project, "#{acme.id}:" => nil }.each do |place, at|
      post cards_path, params: { place:, card: { title: "In #{place}", type: 'feature' } }

      card = Card.find_by!(title: "In #{place}")
      assert_equal [acme, at], [card.organisation, card.project]
    end
  end

  test 'create rejects a place in an organisation the user is not a member of' do
    assert_no_difference -> { Card.count } do
      post cards_path, params: { place: "#{organisations(:globex).id}:",
                                 card: { title: 'Cross-tenant card', type: 'feature' } }
    end

    assert_response :unprocessable_entity
    assert_select '[role=alert] li'
  end

  test 'the new form offers only the people and workflows of the place it opens on' do
    project = Project.create!(name: 'Onboarding', organisation: organisations(:acme))

    get new_card_path(organisation_id: organisations(:acme).id, project_id: project.id)

    assert_select '#card_place option[selected]', text: 'Onboarding'
    assert_select '#card_assignee_id option:not([disabled]):not([value=""])' do |options|
      assert_equal [organisations(:acme).id], options.pluck('data-organisation-id').uniq
      assert_equal organisations(:acme).members.count, options.size
      assert_equal 'You', options.first.text
    end
    # The default is the blank option, by name, and it is where the card starts.
    assert_select '#card_starting_workflow_id option[value=""]', text: project.default_workflow.name
    assert_select '[data-target=status]', text: project.default_workflow.entry_status.label
  end

  test 'an invalid card shows the form again with what was typed and where it was going' do
    project = Project.create!(name: 'Onboarding', organisation: organisations(:acme))

    post cards_path, params: { place: "#{organisations(:acme).id}:#{project.id}", another: '1',
                               card: { title: ' ', type: 'bug', description: '**Half** written',
                                       assignee_id: users(:two).id } }

    assert_response :unprocessable_entity
    assert_select '[role=alert] li', text: "Title can't be blank"
    assert_select 'textarea#card_description', text: '**Half** written'
    assert_select '#card_place option[selected]', text: 'Onboarding'
    assert_select '#card_assignee_id option[selected][value=?]', users(:two).id
    assert_select 'input[name="card[type]"][value=bug][checked]'
    assert_select 'input[name=another][checked]'
  end

  test 'creating another opens the form again, keeping all but the words' do
    project = Project.create!(name: 'Onboarding', organisation: organisations(:acme))

    post cards_path, params: { place: "#{organisations(:acme).id}:#{project.id}", another: '1',
                               card: { title: 'First', description: 'Words', type: 'chore',
                                       assignee_id: users(:two).id } }
    follow_redirect!

    assert_equal new_card_path, path
    assert_equal I18n.t('flash.cards.created', card: 'First'), flash[:notice]
    assert_select '#card_place option[selected]', text: 'Onboarding'
    assert_select '#card_assignee_id option[selected][value=?]', users(:two).id
    assert_select 'input[name="card[type]"][value=chore][checked]'
    assert_select 'input[name=another][checked]'
    assert_select 'textarea#card_title', text: ''
    assert_select 'textarea#card_description', text: ''
  end

  test 'another card is never assigned to somebody outside the organisation' do
    get new_card_path(another: 1, organisation_id: users(:one).personal_organisation.id,
                      assignee_id: users(:two).id)

    assert_response :success
    assert_select '#card_assignee_id option[selected]', count: 0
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
    assert_select 'form [name=?]', 'card[title]'
    assert_select "[name='card[organisation_id]'], [name=place]", count: 0
  end

  # The new form is the one place the organisation is still a choice, and it opens on the viewer's
  # own — a card nobody files anywhere is a personal card, not a guess at whichever org sorts first.
  test 'the new form opens on the personal organisation and lets it be changed' do
    get new_card_path

    assert_response :success
    assert_select 'select#card_place:not([disabled]) option[selected][value=?]',
                  "#{users(:one).personal_organisation.id}:"
    assert_select 'select#card_place option[value=?]', "#{organisations(:acme).id}:"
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

  test 'update refuses an assignee who is not there, beside the field, and saves nothing' do
    patch card_path(@card),
          params: { card: { title: 'Renamed', assignee_id: SecureRandom.uuid } }

    assert_response :unprocessable_entity
    assert controller.instance_variable_get(:@resource).errors.added?(:assignee, :not_a_member)
    assert_not_equal 'Renamed', @card.reload.title
  end

  # Position is owned by the show page's affordances and the board, not the form.
  test 'edit form renders no status control at all' do
    @card.update!(state: todo.id)

    get edit_card_path(@card)

    assert_response :success
    assert_no_match(/name="card\[state\]"/, response.body)
  end

  # The confirmation that notices a deleted card sits in the closed dialog; edit.js reveals this.
  test 'edit renders a hidden page notice for a card that disappears' do
    get edit_card_path(@card)

    notice = response.parsed_body.at_css('main #card-gone[role="alert"][hidden]')
    assert notice, 'no hidden alert on the page'
    assert_nil notice.ancestors('dialog').first
    assert_match 'deleted or you no longer have access', notice['data-message']
  end

  # `state` must stay out of BASELINE_ATTRIBUTES: the form never renders it, so a baseline for it
  # would make every Advance and Pause look unchanged and be dropped by FieldLevelWrites.
  test 'the edit form publishes no baseline for a field it does not render' do
    get edit_card_path(@card)

    assert_no_match(/card\[_baseline\]\[state\]/, response.body)
  end

  # The retry posts what the refused form holds, so a baseline of the draft instead of the saved
  # card would make the draft look untouched, and drop it.
  test 'a retry after a refused save keeps everything the first try changed' do
    @card.update!(type: :bug, description: 'Before')
    originals = { title: @card.title, type: 'bug', description: 'Before' }
    patch card_path(@card), params: { card: { title: '', type: 'chore', description: 'Draft',
                                              _baseline: originals } }
    assert_response :unprocessable_entity

    baseline = css_select('input[name^="card[_baseline]"]').to_h do |input|
      [input['name'][/\[(\w+)\]\z/, 1], input['value']]
    end
    patch card_path(@card), params: { card: { title: 'Fixed', type: 'chore', description: 'Draft',
                                              _baseline: baseline } }

    assert_equal %w[Fixed chore Draft], @card.reload.values_at(:title, :type, :description)
  end

  test 'a refused save keeps the assignee picked, or none, for the retry' do
    [[nil, users(:two).id], [users(:two), '']].each do |assignee, picked|
      @card.update!(assignee:)
      patch card_path(@card),
            params: { card: { title: '', assignee_id: picked,
                              _baseline: { title: @card.title, assignee_id: assignee&.id.to_s } } }

      assert_response :unprocessable_entity
      assert_select '#card_assignee_id option[selected]', picked.present? ? 1 : 0
      assert_select '#card_assignee_id option[selected][value=?]', picked if picked.present?
      assert_select 'input[name="card[_baseline][assignee_id]"][value=?]', assignee&.id.to_s
      assert_equal [assignee], [@card.reload.assignee]
    end
  end

  # Whoever was picked is not in the list, and a list showing nobody would unassign the card. With
  # a blank title too, the title is all the refusal is about.
  test 'a refused save that picked somebody who has left shows the assignee the card has' do
    @card.update!(assignee: users(:two), description: 'Before')
    gone = User.create!(email_address: 'gone@example.test')

    [@card.title, ''].each do |title|
      patch card_path(@card),
            params: { card: { title:, description: 'Draft', assignee_id: gone.id,
                              _baseline: { title: @card.title, description: 'Before',
                                           assignee_id: users(:two).id } } }

      assert_response :unprocessable_entity
      assert_select '#card_assignee_id option[selected][value=?]', users(:two).id
      assert_select 'textarea#card_description', text: 'Draft'
      assert_select 'input[name="card[_baseline][description]"][value=?]', 'Before'
    end
  end

  test 'update answers 204 with no body when X-Sync-Request is present' do
    patch card_path(@card),
          params: { card: { title: 'Renamed' } },
          headers: {
            'Accept' => 'text/html',
            'X-Requested-With' => 'XMLHttpRequest',
            'X-Sync-Request' => '1'
          }

    # Not a redirect. The client follows redirects, so a 303 here means every drag silently
    # downloads the whole cards#show page and discards it.
    assert_response :no_content
    assert_empty response.body
    assert_equal 'Renamed', @card.reload.title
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

  test 'show wraps the card in <sync-stream> on its own card stream' do
    get card_path(@card)

    assert_response :success
    assert_match(/<sync-stream[^>]+subscription="[^"]*Sync::CardChannel/, response.body)
    assert_match(/card_id[^"]*#{@card.id}/, response.body)

    heads = sync_stream_heads(response.body)
    # The card's own stream, its children's and its organisation's — NOT the board's `cards:org:`
    # collection stream. A detail page on that would refetch for every card in the organisation,
    # so one person dragging would cost everyone else a request per drop.
    assert_equal [Sync::Streams.for_record(@card.id), Sync::Streams.for_children(@card.id),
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
    Card::Close.call(card: closed, outcome: outcomes(:acme_shipped), actor: users(:one))
    elsewhere = in_project('Elsewhere', todo, Project.create!(name: 'Other',
                                                              organisation: organisations(:acme)))

    get cards_path(project_id: board_project.id)

    assert_response :success
    assert_select "#dropzone-#{on_hold.id} article h4", text: waiting.title
    assert_select "#dropzone-#{doing.id} article h4", text: working.title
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

  test 'the picker lists projects under their organisations' do
    beta = Organisation.create!(name: 'Beta Inc', creator: users(:one))
    OrganisationMembership.create!(user: users(:one), organisation: beta)
    apollo = Project.create!(name: 'Apollo', organisation: organisations(:acme))
    gemini = Project.create!(name: 'Apollo', organisation: beta)

    get cards_path

    { organisations(:acme) => apollo, beta => gemini }.each do |organisation, project|
      assert_select "section[aria-labelledby='projects-#{organisation.id}']" do
        assert_select 'h2', text: organisation.name
        assert_select 'li a', count: 1
        assert_select 'li a[href=?]', cards_path(project_id: project.id)
      end
    end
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

  test 'a board opened by default refetches itself, whatever another tab has opened since' do
    apollo = Project.create!(name: 'Apollo', organisation: organisations(:acme))
    gemini = Project.create!(name: 'Gemini', organisation: organisations(:acme))
    get cards_path(project_id: apollo.id)
    get cards_path(blocked: 'yes')
    url = css_select('sync-stream').first['url']
    # No workflow: the board follows the project's default.
    assert_equal cards_path(project_id: apollo.id, blocked: 'yes'), url

    get cards_path(project_id: gemini.id)
    get "#{url}&sync_fragment=1"
    assert_select 'h1', text: /Apollo/

    get cards_path
    assert_select 'h1', text: /Gemini/, count: 1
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

  # A refetch is a board asking for its own fragment back. When its project has gone, or the viewer
  # lost access to it, the picker is not a fragment the client can morph — and the stale page has to
  # learn its board is gone rather than be handed something else.
  test 'a sync refetch for a project the viewer cannot see is a 404, not the picker' do
    Project.create!(name: 'Apollo', organisation: organisations(:acme))
    Project.create!(name: 'Gemini', organisation: organisations(:acme))

    get cards_path(project_id: SecureRandom.uuid, sync_fragment: 1)

    assert_response :not_found
  end

  # The full page falls back to the viewer's only project; a refetch must not, or a tab left open
  # on a deleted board would quietly morph into a different project's board.
  test 'a sync refetch for a vanished project does not fall back to another board' do
    in_project('Somebody else', todo, board_project)

    get cards_path(project_id: SecureRandom.uuid, sync_fragment: 1)

    assert_response :not_found
  end

  test "a board's header names its project, and opens the others' boards with the same filters" do
    apollo = Project.create!(name: 'Apollo', organisation: organisations(:acme))
    gemini = Project.create!(name: 'Gemini', organisation: organisations(:acme))
    Project.create!(name: 'Theirs', organisation: organisations(:globex))

    get cards_path(project_id: apollo.id, blocked: 'yes')

    assert_response :success
    assert_no_match(/Theirs/, response.body, 'the header listed a project from another org')
    assert_select 'a[role=menuitem][aria-current=page]', text: 'Apollo'
    assert_select 'a[role=menuitem][href=?]', cards_path(project_id: gemini.id, blocked: 'yes'),
                  text: 'Gemini'
    assert_select 'h1 a[href=?]', organisation_project_path(organisations(:acme), apollo)

    get organisation_project_path(organisations(:acme), apollo)
    assert_select 'a[role=menuitem][href=?]',
                  organisation_project_path(organisations(:acme), gemini), text: 'Gemini'
  end

  test "a board's cards show who has them" do
    card = create_card_in('Mine', todo)
    card.update!(assignee: users(:one))
    get cards_path(project_id: board_project.id)

    assert_select "#card-#{card.id} [title=?]", users(:one).email_address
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
    Card::Close.call(card: @card, outcome: outcomes(:acme_shipped), actor: users(:one))

    get card_path(@card)

    assert_response :success
    assert_match(/Reopen/, response.body)
    assert_no_match(/>Close</, response.body)
  end

  test 'the close control offers the outcomes of the card workflow' do
    get card_path(@card)

    assert_select 'button[name="outcome_id"]' do |buttons|
      assert_equal ['Shipped', "Won't do", 'Duplicate'], buttons.map(&:text)
      assert_equal outcomes(:acme_shipped).id, buttons.first['value']
    end
  end

  # The outcome and the closer used to live only in a tooltip, out of reach of touch and keyboard.
  test 'a closed card says on the page why and by whom it was closed, and keeps its status' do
    @card.update!(state: doing.id)
    Card::Close.call(card: @card, outcome: outcomes(:acme_wont_do), actor: users(:one))

    get card_path(@card)

    assert_response :success
    ago = I18n.t('cards.comments.ago', time: 'less than a minute')
    note = I18n.t('cards.timeline.closure_by', outcome: "Won't do", time: ago,
                                               person: I18n.t('cards.comments.you'))
    assert_select 'p', text: note do
      assert_select 'time[datetime]', text: ago
    end
    assert_match(/Plan · Doing/, response.body)
  end

  test 'an ordinary edit keeps the generic notice' do
    patch card_path(@card), params: { card: { title: 'Renamed' } }

    assert_equal I18n.t('flash.actions.update.notice', resource_name: 'Card'), flash[:notice]
  end

  test 'activity rows say what each move was, naming each status' do
    @card.update!(state: doing.id)
    @card.update!(state: on_hold.id)
    @card.update!(state: doing.id)

    get card_path(@card)

    assert_select 'ol li', count: 4
    verbs = css_select('[data-timeline-verb]').map { it.text.squish }
    expected = %w[resumed paused moved created].map { I18n.t(it, scope: 'cards.timeline') }
    expected.zip(verbs) { |verb, row| assert_operator row, :start_with?, verb }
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
    assert_match(/name="outcome_id" value="#{outcomes(:acme_shipped).id}"/, response.body)
  end

  test 'the close offer is absent anywhere short of the end' do
    @card.update!(state: done.id)

    get card_path(@card)

    assert_no_match(/Close as Shipped/, response.body)
  end

  test 'the description renders as markdown' do
    @card.update!(description: '## Steps')

    get card_path(@card)

    assert_select 'h4', text: 'Steps'
  end

  test 'a card with no description links to adding one' do
    @card.update!(description: '')

    get card_path(@card)

    link = %(<a href="#{edit_card_path(@card)}">Add one</a>)
    assert_includes response.body, "No description yet. #{link}"
  end

  # Which status each action picks is Card::ActionsTest's; these check the panel draws it.
  test 'the panel advances to the next status, and pauses an In progress card' do
    @card.update!(state: todo.id)
    get card_path(@card)
    assert_select 'button[data-verb="advance"]', text: 'Advance to Plan · Doing'
    assert_select 'button[data-verb="pause"]', count: 0

    @card.update!(state: doing.id)
    get card_path(@card)
    assert_select 'button[data-verb="pause"]', text: 'Pause in On hold'
  end

  test 'the panel offers to resume a paused card' do
    @card.update!(state: doing.id)
    @card.update!(state: on_hold.id)

    get card_path(@card)

    assert_select 'button[data-verb="resume"]', text: 'Resume in Plan · Doing'
  end

  test 'a move the viewer may not make is disabled, with the reason beside it' do
    @card.update!(state: todo.id)
    doing.update!(requires_assignee: true)
    done.update!(requires_assignee: true)
    statuses(:acme_build_todo).update!(requires_assignee: true)
    statuses(:acme_build_doing).update!(requires_assignee: true)
    statuses(:acme_build_done).update!(requires_assignee: true)

    get card_path(@card)

    reason = I18n.t('commands.refused.assignee_required', status: 'Doing')
    button = css_select('button[data-verb="advance"][disabled]').first
    assert_select "##{button['aria-describedby']}", text: reason
    assert_select "button[name='status_id'][value='#{doing.id}'][disabled]"
  end

  test 'Move to lists every status, the current one marked' do
    @card.update!(state: todo.id)

    get card_path(@card)

    assert_select 'details button[name="status_id"]', count: 8
    assert_select "details button[aria-current='true'][value='#{todo.id}'][disabled]"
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
      Card.create!(title:, type: :feature, creator: users(:one),
                   organisation_id: project.organisation_id, project:, state: status.id)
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
