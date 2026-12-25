# frozen_string_literal: true

require 'test_helper'

# Asking before a parent with open children is closed, from the page and from the board.
# Which actions ask, and about what, is Card::Confirmable's.
class CardConfirmationsControllerTest < ActionDispatch::IntegrationTest
  setup do
    @foreign = Card.create!(title: 'Abroad', type: :bug, creator: users(:two),
                            organisation: organisations(:globex))
    sign_in_as(users(:one))
    @parent = card('Improve booking')
    @child = child('Booking form')
    @shipped = outcomes(:acme_shipped)
  end

  def card(title)
    Card.create!(title:, type: :feature, creator: users(:one), organisation: organisations(:acme))
  end

  def child(title)
    card(title).tap { Card::SetParent.call(card: it, actor: users(:one), parent: @parent) }
  end

  def submit_form
    form = css_select("form[action^='/cards/#{@parent.id}/']").first
    fields = form.css('input').to_h { [it['name'], it['value']] }
    patch form['action'], params: fields.except('_method', 'authenticity_token')
  end

  test 'closing shows the open children, and the button there finishes it' do
    patch close_card_path(@parent), params: { outcome_id: @shipped.id }
    assert_not @parent.reload.closed?
    follow_redirect!
    assert_response :ok
    assert_select "li a[href='#{card_path(@child)}'] span", text: 'Booking form'
    assert_select 'p', text: I18n.t('cards.confirmation.actions.close', outcome: @shipped.name)

    submit_form
    assert_redirected_to card_path(@parent)
    assert_predicate @parent.reload, :closed?
    assert_not @child.reload.closed?
  end

  test 'a child added since is shown before the card is closed' do
    get card_confirmation_path(@parent, perform: 'close', outcome_id: @shipped.id)
    child('Added since')
    submit_form

    assert_not @parent.reload.closed?
    assert_equal I18n.t('cards.confirmation.changed'), flash[:alert]
    follow_redirect!
    assert_select 'li', text: /Added since/
    submit_form
    assert_predicate @parent.reload, :closed?
  end

  test 'starting a blocked card shows its blockers, on the page and before deleting one' do
    Card::AddBlocker.call(card: @child, actor: users(:one), blocker: @parent)
    patch move_card_path(@child), params: { status_id: statuses(:acme_plan_doing).id }
    follow_redirect!
    assert_select 'h1', text: I18n.t('cards.confirmation.heading_start', card: 'Booking form')
    assert_select "[aria-labelledby=open_blockers] a[href='#{card_path(@parent)}']"
    form = css_select("form[action='#{move_card_path(@child)}']").first
    patch form['action'], params: form.css('input').to_h { [it['name'], it['value']] }
                                      .except('_method', 'authenticity_token')
    assert_equal statuses(:acme_plan_doing), @child.reload.status

    get edit_card_path(@parent)
    assert_select '#delete-detail li', text: 'Booking form'
    fields = css_select('#confirm-delete input').to_h { [it['name'], it['value']] }
    delete card_path(@parent), params: fields.except('unblocked_digest', '_method')
    assert Card.exists?(@parent.id)
    delete card_path(@parent), params: fields.except('_method')
    assert_not Card.exists?(@parent.id)
  end

  test 'reopening a blocked card into In progress asks' do
    doing = statuses(:acme_plan_doing)
    Card::Move.call(card: @child, actor: users(:one), to: doing)
    Card::AddBlocker.call(card: @child, actor: users(:one), blocker: @parent)
    Card::Close.call(card: @child, actor: users(:one), outcome: @shipped)
    patch reopen_card_path(@child)

    assert_redirected_to card_confirmation_path(@child, perform: 'reopen')
    follow_redirect!
    assert_select 'p', text: I18n.t('cards.confirmation.actions.reopen', status: doing.label)
  end

  test 'an undo is finished from the page too' do
    Card::Close.call(card: @child, actor: users(:one), outcome: @shipped)
    Card::Close.call(card: @parent, actor: users(:one), outcome: @shipped)
    token = Card::Reopen.call(card: @parent, actor: users(:one)).value
    Card::Reopen.call(card: @child, actor: users(:one))

    patch undo_card_path(@parent), params: { undo: token.to_params }
    follow_redirect!
    assert_select 'p', text: I18n.t('cards.confirmation.actions.undo.reopen')
    submit_form
    assert_predicate @parent.reload, :closed?
  end

  test 'a relocation names where the card goes and how it is closed there' do
    project = Project.create!(name: 'Website', organisation: organisations(:acme))
    done = statuses(:acme_plan_done).tap { it.update!(closes_with_outcome: @shipped) }
    get card_confirmation_path(@parent, perform: 'relocate', project_id: project.id,
                                        status_id: done.id)

    assert_select 'p', text: /Website.+#{done.name}.+#{@shipped.name}/
    submit_form
    assert_equal [project, true], [@parent.reload.project, @parent.closed?]
  end

  test 'a drag is told which page to open, and that page leads back to the board' do
    done = statuses(:acme_plan_done).tap { it.update!(closes_with_outcome: @shipped) }
    patch move_card_path(@parent), params: { status_id: done.id },
                                   headers: { 'X-Sync-Request' => 'true' }
    assert_response :unprocessable_content

    get "#{response.headers['X-Confirm-Page']}&return_to=#{CGI.escape('/cards?view=board')}"
    assert_select "a[href='/cards?view=board']", text: I18n.t('cards.confirmation.cancel')
    submit_form
    assert_equal [done.id, true], [@parent.reload.current_state, @parent.closed?]
  end

  test 'looking changes nothing, and says when there is nothing to confirm or it is refused' do
    Card::Close.call(card: @child, actor: users(:one), outcome: @shipped)
    get card_confirmation_path(@parent, perform: 'close', outcome_id: @shipped.id)
    assert_select 'main', text: /#{I18n.t('cards.confirmation.not_needed')}/
    assert_not @parent.reload.closed?

    get card_confirmation_path(@parent, perform: 'close', outcome_id: 'gone')
    assert_select 'main', text: /#{I18n.t('commands.refused.outcome_unavailable')}/
    assert_select "form[action^='/cards/']", count: 0
  end

  test 'only a known action on a visible card, and no link off the site' do
    get card_confirmation_path(@parent, perform: 'destroy')
    assert_response :bad_request
    get card_confirmation_path(@foreign, perform: 'close')
    assert_response :not_found
    get card_confirmation_path(@parent, perform: 'close', outcome_id: @shipped.id,
                                        return_to: 'https://example.com/')
    assert_select "a[href='https://example.com/']", count: 0
  end

  test 'deleting says how many children are left, and asks again when they change' do
    get edit_card_path(@parent)
    seen = css_select('input[name=children_digest]').first['value']
    assert_select 'body', text: /#{I18n.t('cards.confirmation.children_left.one')}/
    child('Added since')
    fields = { title_digest: Card::Destroy.title_digest(@parent), children_digest: seen }

    delete card_path(@parent), params: fields
    assert Card.exists?(@parent.id)
    delete card_path(@parent),
           params: fields.merge(children_digest: Card::Destroy.children_digest(@parent))
    assert_not Card.exists?(@parent.id)
    assert_nil @child.reload.parent_id
  end
end
