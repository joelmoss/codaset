# frozen_string_literal: true

require 'test_helper'

# The pages and endpoints of #87: a project's boards and switcher, the organisation-wide board, the
# cards by category, picking a workflow for a new card, relocating a card, and changing which
# workflows a project uses or archiving one — each with its preview. What the commands decide is
# tested with the commands; this tests the wiring.
class ManyWorkflowsTest < ActionDispatch::IntegrationTest
  setup do
    sign_in_as(users(:one))
    @triage = bug_triage
    @delivery = delivery
    @platform = two_workflow_project(triage: @triage, delivery_workflow: @delivery)
    @org = organisations(:acme)
  end

  def card(title, status, project: @platform)
    Card.create!(title:, type: :bug, creator: users(:one), project:, organisation: @org,
                 state: status.id, starting_workflow_id: status.workflow_id)
  end

  def column_titles = css_select('kanban-column h3').map { it.text.strip }

  # What the page's undo bar would post back.
  def rendered_undo_fields
    css_select('card-undo input[name^="undo["]').to_h do |input|
      [input['name'][/undo\[(\w+)\]/, 1], input['value']]
    end
  end

  # --- Boards -----------------------------------------------------------------------------------

  test 'a project board shows its default workflow, and the switcher offers its others' do
    get cards_path(project_id: @platform.id)

    assert_response :success
    assert_equal ['New', 'Confirmed', 'Fixing', 'Waiting on reporter', 'Fixed'], column_titles
    assert_select 'nav[aria-label="Board"] a[aria-current="page"]', text: /Bug triage/
    assert_select 'nav[aria-label="Board"] a[href=?]',
                  cards_path(project_id: @platform.id, workflow_id: @delivery.id), text: 'Delivery'
    assert_select 'nav[aria-label="Board"] a[href=?]',
                  organisation_project_path(@org, @platform, layout: 'board'), text: 'By category'
  end

  test 'a project on one workflow is not offered its cards by category beside its board' do
    @platform.project_workflows.where(workflow: @delivery).delete_all

    get cards_path(project_id: @platform.id)

    assert_select 'nav[aria-label="Board"] a[href=?]',
                  organisation_project_path(@org, @platform, layout: 'board'), count: 0
  end

  # The switcher renders from the project's workflows, which another person can change while the
  # board is open; the refetch after their write is the only way it hears, so it has to be in it.
  test "a board's refetch carries the switcher with the project's current workflows and default" do
    editorial = workflows(:acme_editorial)
    @platform.project_workflows.create!(workflow: editorial)
    @platform.update!(default_workflow: @delivery)

    get cards_path(project_id: @platform.id, sync_fragment: 1)

    assert_select 'sync-stream nav[aria-label="Board"]' do
      assert_select 'a[href=?]', cards_path(project_id: @platform.id, workflow_id: editorial.id),
                    text: editorial.name
      assert_select 'a[aria-current="page"]', text: /Delivery\s*Default/
      assert_select 'a', text: /Bug triage/ do |links|
        assert_no_match(/Default/, links.text)
      end
    end
  end

  test "the organisation-wide board's refetch carries the projects using the workflow" do
    other = Project.create!(name: 'Mobile', organisation: @org, default_workflow: @delivery)

    get cards_path(workflow_id: @delivery.id, across: 'organisation', sync_fragment: 1)

    assert_select 'sync-stream nav[aria-label="Board"] a[href=?]',
                  cards_path(project_id: other.id, workflow_id: @delivery.id), text: 'Mobile'
  end

  test 'a project board shows another of its workflows when asked' do
    card('Ship the API', status_named(@delivery, 'Building'))

    get cards_path(project_id: @platform.id, workflow_id: @delivery.id)

    assert_equal %w[Backlog Building Shipped], column_titles
    assert_select 'article', text: /Ship the API/
  end

  test 'a workflow the project does not use falls back to its default on a page load' do
    get cards_path(project_id: @platform.id, workflow_id: workflows(:acme_editorial).id)

    assert_response :success
    assert_equal ['New', 'Confirmed', 'Fixing', 'Waiting on reporter', 'Fixed'], column_titles
  end

  # Not another board's columns morphed in under the old heading.
  test 'a refetch of a board that no longer exists answers 404' do
    get cards_path(project_id: @platform.id, workflow_id: workflows(:acme_editorial).id,
                   sync_fragment: 1)
    assert_response :not_found

    @delivery.update!(archived_at: Time.current)
    get cards_path(workflow_id: @delivery.id, across: 'organisation', sync_fragment: 1)
    assert_response :not_found
  end

  test 'the organisation-wide board shows every project on the workflow, counts and no limits' do
    other = Project.create!(name: 'Mobile', organisation: @org, default_workflow: @delivery)
    status_named(@delivery, 'Building').update!(card_limit: 1, card_limit_blocks: true)
    card('Ours', status_named(@delivery, 'Building'))
    card('Theirs', status_named(@delivery, 'Building'), project: other)

    get cards_path(workflow_id: @delivery.id, across: 'organisation')

    assert_response :success
    assert_select 'h1', text: /Delivery/
    assert_select 'article', text: /Ours/
    assert_select 'article', text: /Theirs/
    assert_select "#count-#{status_named(@delivery, 'Building').id}", text: '2'
    assert_select 'kanban-column[data-card-limit]', count: 0
    assert_select 'nav[aria-label="Board"] a[href=?]',
                  cards_path(project_id: other.id, workflow_id: @delivery.id), text: 'Mobile'
  end

  test 'the organisation-wide board listens to the project streams whose names it renders' do
    get cards_path(workflow_id: @delivery.id, across: 'organisation')

    assert_match "project:#{@platform.id}", response.body
  end

  test 'the project board counts one project cards against a limit' do
    other = Project.create!(name: 'Mobile', organisation: @org, default_workflow: @delivery)
    building = status_named(@delivery, 'Building')
    building.update!(card_limit: 2)
    card('Ours', building)
    card('Theirs', building, project: other)

    get cards_path(project_id: @platform.id, workflow_id: @delivery.id)

    assert_select "#count-#{building.id}", text: '1 / 2'
  end

  # --- By category ------------------------------------------------------------------------------

  test "a project's page gathers the cards of all its workflows by category" do
    card('Triage me', status_named(@triage, 'New'))
    card('Build me', status_named(@delivery, 'Building'))
    card('Fix me', status_named(@triage, 'Fixing'))

    get organisation_project_path(@org, @platform, layout: 'board')

    assert_response :success
    assert_select 'nav[aria-label=Layout] a[aria-current=page]', text: 'By category'
    assert_select '#category-in_progress li', count: 2
    assert_select '#category-triage li', text: /Triage me/
  end

  test 'an old link to the Overview opens the project by category, with its filters' do
    get "#{organisation_project_path(@org, @platform)}/overview?blocked=yes&other=1"

    assert_redirected_to organisation_project_path(@org, @platform, blocked: 'yes', layout: 'board')
  end

  # A board opened without `workflow_id` shows the project's default, so when somebody changes the
  # default the refetch resolves to the new one; whatever names the workflow has to follow it, or
  # the heading names one workflow over another's columns and "Edit workflow" opens the wrong one.
  test "a board's refetch names the project's new default in its heading and Edit workflow link" do
    Projects::SetDefaultWorkflow.call(project: @platform, actor: users(:one),
                                      workflow_id: @delivery.id)

    get cards_path(project_id: @platform.id, sync_fragment: 1)

    assert_select 'sync-stream h1', text: "#{@platform.name} — Delivery"
    assert_select 'sync-stream a[href=?]', workflow_path(@delivery), text: 'Edit workflow'
  end

  test "the organisation-wide board's refetch names its workflow in its heading and Edit link" do
    get cards_path(workflow_id: @delivery.id, across: 'organisation', sync_fragment: 1)

    assert_select 'sync-stream h1', text: 'Delivery — every project'
    assert_select 'sync-stream a[href=?]', workflow_path(@delivery), text: 'Edit workflow'
  end

  test "a project page's refetch carries the project's current workflows" do
    editorial = workflows(:acme_editorial)
    @platform.project_workflows.create!(workflow: editorial)

    get organisation_project_path(@org, @platform, sync_fragment: 1)

    assert_select 'sync-stream nav[data-card-views] a[href=?]',
                  cards_path(project_id: @platform.id, workflow_id: editorial.id),
                  text: /#{editorial.name}/
  end

  # A rename signals the open page, and the refetch is all it gets: a heading left outside the
  # fragment would go on naming the project by its old name until a full reload.
  test "a project page's refetch names the project by its new name in its heading" do
    @platform.update!(name: 'Renamed platform')

    get organisation_project_path(@org, @platform, sync_fragment: 1)

    assert_select 'sync-stream h2', text: 'Renamed platform'
  end

  # --- New card ---------------------------------------------------------------------------------

  test 'a new card form offers the workflows of each project' do
    get new_card_path(organisation_id: @org.id, project_id: @platform.id)

    assert_select 'select#card_starting_workflow_id option[value=?][data-project-ids*=?]',
                  @delivery.id, @platform.id
  end

  test 'a new card starts on the workflow picked' do
    post cards_path, params: { card: { title: 'Ship', type: 'feature', organisation_id: @org.id,
                                       project_id: @platform.id,
                                       starting_workflow_id: @delivery.id } }

    assert_equal 'Backlog', Card.find_by!(title: 'Ship').status.name
  end

  # --- Relocating a card ------------------------------------------------------------------------

  test 'the move page preselects a status by category and previews the move' do
    fixing = card('Fixing it', status_named(@triage, 'Fixing'))

    get relocation_card_path(fixing, project_id: @platform.id, workflow_id: @delivery.id)

    assert_response :success
    assert_select 'select[name=status_id] option[selected][value=?]',
                  status_named(@delivery, 'Building').id
    # Server-rendered for the preselected status, and each option carries what the script shows.
    assert_select '[data-relocation-summary][aria-live=polite] [data-relocation-to]',
                  text: status_named(@delivery, 'Building').label
    assert_select 'select[name=status_id] option[data-label][data-colour]',
                  count: @delivery.statuses.active.count
  end

  # Submitting the card's own place is refused by Card::Relocate; the page says so up front.
  test 'the move page holds its submit back until the destination differs from where it is' do
    fixing = card('Fixing it', status_named(@triage, 'Fixing'))

    get relocation_card_path(fixing)

    assert_select 'form[data-relocation-preview][data-current-status=?]', fixing.current_state
    assert_select 'button[type=submit][aria-disabled=true][aria-describedby=relocation-unchanged]',
                  text: 'Move card'
    assert_select '#relocation-unchanged:not([hidden])',
                  text: /different project, workflow or status/

    get relocation_card_path(fixing, project_id: @platform.id, workflow_id: @delivery.id)

    assert_select 'button[type=submit][aria-disabled]', count: 0
    assert_select '#relocation-unchanged[hidden]'
  end

  test 'moving a card to another workflow goes through the command' do
    fixing = card('Fixing it', status_named(@triage, 'Fixing'))

    patch relocate_card_path(fixing), params: { project_id: @platform.id,
                                                status_id: status_named(@delivery, 'Shipped').id }

    assert_redirected_to card_path(fixing)
    assert_equal 'Shipped', fixing.reload.status.name
  end

  test 'a refused relocation says why' do
    fixing = card('Fixing it', status_named(@triage, 'Fixing'))
    elsewhere = Project.create!(name: 'Elsewhere', organisation: @org)

    patch relocate_card_path(fixing), params: { project_id: elsewhere.id }

    assert_redirected_to relocation_card_path(fixing, project_id: elsewhere.id)
    assert_equal I18n.t('commands.refused.workflow_needed'), flash[:alert]
  end

  test 'a project that is named but not there is refused, never read as no project' do
    fixing = card('Fixing it', status_named(@triage, 'Fixing'))
    globex = Project.create!(name: 'Globex', organisation: organisations(:globex))

    patch relocate_card_path(fixing), params: { project_id: globex.id }

    assert_equal I18n.t('commands.refused.project_missing'), flash[:alert]
    assert_equal @platform, fixing.reload.project
  end

  test 'a relocation offers its undo, which puts the card back where it was' do
    fixing = card('Fixing it', status_named(@triage, 'Fixing'))
    elsewhere = Project.create!(name: 'Elsewhere', organisation: @org)
    patch relocate_card_path(fixing), params: { project_id: elsewhere.id,
                                                status_id: statuses(:acme_build_doing).id }
    follow_redirect!

    assert_select 'main > card-undo p',
                  text: I18n.t('flash.cards.relocated', status: 'Build · Doing')
    patch undo_card_path(fixing), params: { undo: rendered_undo_fields }

    assert_equal I18n.t('flash.cards.undone'), flash[:notice]
    assert_equal @platform, fixing.reload.project
    assert_equal 'Fixing', fixing.status.name
  end

  # Keeping its status writes no transition, so the timeline reads the relocation from the card's
  # events: the project it went to, and the one its undo put it back in.
  test 'a relocation that keeps the status, and its undo, show in the timeline' do
    fixing = card('Fixing it', status_named(@triage, 'Fixing'))
    other = Project.create!(name: 'Other', organisation: @org, default_workflow: @triage)
    patch relocate_card_path(fixing), params: { project_id: other.id }
    follow_redirect!
    patch undo_card_path(fixing), params: { undo: rendered_undo_fields }

    get card_path(fixing)

    verbs = css_select('[data-timeline-entry="relocate"] [data-timeline-verb]')
            .map { it.text.squish }
    assert_equal ["#{I18n.t('cards.timeline.relocate_undo')} Platform",
                  "#{I18n.t('cards.timeline.relocate')} Other"], verbs
  end

  test 'the timeline says when a card leaves its project, or an undo puts it back in none' do
    fixing = card('Fixing it', status_named(@triage, 'Fixing'), project: nil)
    other = Project.create!(name: 'Other', organisation: @org, default_workflow: @triage)
    patch relocate_card_path(fixing), params: { project_id: other.id }
    follow_redirect!
    patch undo_card_path(fixing), params: { undo: rendered_undo_fields }
    patch relocate_card_path(fixing), params: { project_id: other.id }
    patch relocate_card_path(fixing), params: { project_id: '' }

    get card_path(fixing)

    verbs = css_select('[data-timeline-entry="relocate"] [data-timeline-verb]')
            .map { it.text.squish }
    assert_equal [I18n.t('cards.timeline.relocate_no_project'),
                  "#{I18n.t('cards.timeline.relocate')} Other",
                  I18n.t('cards.timeline.relocate_undo_no_project'),
                  "#{I18n.t('cards.timeline.relocate')} Other"], verbs
  end

  test 'a relocation that closed the card says so, and its undo reopens it and puts it back' do
    doing = statuses(:acme_build_doing)
    outcome = doing.workflow.outcomes.active.first
    doing.update!(closes_with_outcome: outcome)
    fixing = card('Fixing it', status_named(@triage, 'Fixing'))
    elsewhere = Project.create!(name: 'Elsewhere', organisation: @org)
    patch relocate_card_path(fixing), params: { project_id: elsewhere.id, status_id: doing.id }
    follow_redirect!
    assert_predicate fixing.reload, :closed?
    assert_select 'main > card-undo p',
                  text: I18n.t('flash.cards.relocated_and_closed', status: 'Build · Doing',
                                                                   outcome: outcome.name)

    patch undo_card_path(fixing), params: { undo: rendered_undo_fields }

    fixing.reload
    assert_not_predicate fixing, :closed?
    assert_equal @platform, fixing.project
    assert_equal 'Fixing', fixing.status.name
  end

  test 'the undo of a relocation the rules now refuse says why' do
    fixing = card('Fixing it', status_named(@triage, 'Fixing'))
    elsewhere = Project.create!(name: 'Elsewhere', organisation: @org)
    patch relocate_card_path(fixing), params: { project_id: elsewhere.id,
                                                status_id: statuses(:acme_build_doing).id }
    follow_redirect!
    status_named(@triage, 'Fixing').update!(requires_assignee: true)

    patch undo_card_path(fixing), params: { undo: rendered_undo_fields }

    assert_equal I18n.t('commands.refused.assignee_required', status: 'Fixing'), flash[:alert]
    assert_equal elsewhere, fixing.reload.project
  end

  test 'the card panel links to relocation, open or closed' do
    fixing = card('Fixing it', status_named(@triage, 'Fixing'))

    get card_path(fixing)
    assert_select 'aside a[href=?]', relocation_card_path(fixing),
                  text: I18n.t('cards.panel.relocate')

    Card::Close.call(card: fixing, outcome: @triage.outcomes.first, actor: users(:one))
    get card_path(fixing)
    assert_select 'aside a[href=?]', relocation_card_path(fixing)
  end

  test 'the card form no longer changes a card project; the move page does' do
    fixing = card('Fixing it', status_named(@triage, 'Fixing'))
    elsewhere = Project.create!(name: 'Elsewhere', organisation: @org)

    get edit_card_path(fixing)
    assert_select 'select#card_project_id', count: 0
    assert_select 'a[href=?]', relocation_card_path(fixing)

    patch card_path(fixing), params: { card: { title: 'Renamed', project_id: elsewhere.id } }
    assert_equal @platform, fixing.reload.project
    assert_equal 'Renamed', fixing.title
  end

  # --- A project's workflows --------------------------------------------------------------------

  test 'project settings list its workflows and add another' do
    get settings_organisation_project_path(@org, @platform, 'workflows')
    assert_select 'li', text: /Bug triage.*Default/m

    post organisation_project_workflows_path(@org, @platform),
         params: { workflow_id: workflows(:acme_editorial).id }

    assert_redirected_to settings_organisation_project_path(@org, @platform, 'workflows')
    assert @platform.reload.uses?(workflows(:acme_editorial))
  end

  test 'project settings show its workflows read-only, with why, to a member who is not an admin' do
    sign_in_as(users(:two))
    get settings_organisation_project_path(@org, @platform, 'workflows')

    section = response.parsed_body.at_css('section#workflows')
    assert section.at_css('fieldset[disabled]')
    assert_equal I18n.t('projects.workflows_read_only'), section.at_css('[data-read-only]').text
    assert_match(/Bug triage.*Default/m, section.text)
    assert_empty section.css('form, a[href*=removal]')

    get removal_organisation_project_workflow_path(@org, @platform, @delivery)
    assert_redirected_to settings_organisation_project_path(@org, @platform, 'workflows')
    assert_equal I18n.t('commands.refused.not_project_workflow_manager'), flash[:alert]

    patch default_organisation_project_workflow_path(@org, @platform, @delivery)
    assert_equal I18n.t('commands.refused.not_project_workflow_manager'), flash[:alert]
  end

  test 'an admin gets working controls for the project workflows' do
    get settings_organisation_project_path(@org, @platform, 'workflows')

    section = response.parsed_body.at_css('section#workflows')
    assert_nil section.at_css('fieldset[disabled]')
    assert_nil section.at_css('[data-read-only]')
    assert section.at_css('a[href*=removal]')
  end

  test 'makes another workflow the default' do
    patch default_organisation_project_workflow_path(@org, @platform, @delivery)

    assert_equal @delivery, @platform.reload.default_workflow
  end

  test 'removing a workflow previews where its cards land, then moves them' do
    building = card('Build', status_named(@delivery, 'Building'))

    get removal_organisation_project_workflow_path(@org, @platform, @delivery,
                                                   replacement_id: @triage.id)
    assert_response :success
    assert_select 'table tr', text: /Building.*Fixing.*1/m

    delete organisation_project_workflow_path(@org, @platform, @delivery),
           params: { replacement_id: @triage.id }

    assert_redirected_to settings_organisation_project_path(@org, @platform, 'workflows')
    assert_equal 'Fixing', building.reload.status.name
    assert_not @platform.reload.uses?(@delivery)
  end

  # --- Archiving a workflow ---------------------------------------------------------------------

  test 'archiving a workflow previews where its cards land, then moves them' do
    building = card('Build', status_named(@delivery, 'Building'))

    get new_workflow_archive_path(@delivery, replacement_id: @triage.id)
    assert_response :success
    assert_select 'table tr', text: /Building.*Fixing.*1/m

    post workflow_archive_path(@delivery), params: { replacement_id: @triage.id }

    assert_redirected_to workflows_path
    assert_predicate @delivery.reload.archived_at, :present?
    assert_equal 'Fixing', building.reload.status.name
  end
end
