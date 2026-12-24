# frozen_string_literal: true

require 'test_helper'

# Choosing a parent, and what each end of the link then shows. The rules are Card::SetParent's.
class CardParentsControllerTest < ActionDispatch::IntegrationTest
  setup do
    # Before signing in: a card is only ever saved into one of the viewer's organisations.
    @foreign = Card.create!(title: 'Improve booking abroad', type: :bug, creator: users(:two),
                            organisation: organisations(:globex))
    sign_in_as(users(:one))
    @project = Project.create!(name: 'Website', organisation: organisations(:acme))
    @parent = card('Improve booking')
    @child = card('Booking form', project: @project)
  end

  def card(title, **)
    Card.create!(title:, type: :feature, creator: users(:one), organisation: organisations(:acme),
                 **)
  end

  def link(child, parent) = Card::SetParent.call(card: child, actor: users(:one), parent:)

  def offered
    css_select('[id^="candidate-"][id$="-detail"]').map { it['id'][/candidate-(.+)-detail/, 1] }
  end

  test 'offers cards that can be a parent, and tells two with one title apart' do
    twin = card('Improve booking', project: @project)
    link(card('A child'), @parent)

    get edit_card_parent_path(@child, q: 'improve')

    assert_equal [@parent.id, twin.id].sort, offered.sort
    details = css_select('[id$="-detail"]').map(&:text)
    assert_equal 2, details.uniq.size
  end

  test 'the link of one card finds it alone, however many share its title' do
    Array.new(Card::Candidates::LIMIT + 1) { card('Improve booking') }
    get edit_card_parent_path(@child, q: 'Improve booking')
    assert_not_includes offered, @parent.id

    get edit_card_parent_path(@child, q: card_url(@parent))
    assert_equal [@parent.id], offered
  end

  # The notice travels in the session cookie, which holds 4KB.
  test 'a very long title does not break the answer' do
    long = card('Long ' * 1000)
    patch card_parent_path(@child), params: { parent_id: long.id, original_parent_id: '' }
    assert_redirected_to card_path(@child)
    assert_equal long, @child.reload.parent
  end

  test 'names the current parent before it is replaced, and does not offer it again' do
    link(@child, @parent)
    get edit_card_parent_path(@child)

    assert_select "main a[href='#{card_path(@parent)}']", text: 'Improve booking'
    assert_not_includes offered, @parent.id
  end

  test 'a card with children is told why, and offered nothing' do
    link(@child, @parent)
    get edit_card_parent_path(@parent)

    assert_select 'main p', text: I18n.t('cards.parent.has_children')
    assert_select 'form[role=search]', count: 0
  end

  test 'sets the parent, then takes the card out of it' do
    patch card_parent_path(@child), params: { parent_id: @parent.id, original_parent_id: '' }
    assert_redirected_to card_path(@child)
    assert_equal I18n.t('flash.cards.parent_set', parent: 'Improve booking'),
                 flash[:undo]['message']
    assert_equal @parent, @child.reload.parent

    delete card_parent_path(@child), params: { original_parent_id: @parent.id }
    assert_equal I18n.t('flash.cards.parent_removed'), flash[:undo]['message']
    assert_nil @child.reload.parent
  end

  test 'a parent somebody else set meanwhile is kept, and the picker says so' do
    link(@child, @parent)
    patch card_parent_path(@child), params: { parent_id: card('Late').id, original_parent_id: '' }

    assert_redirected_to edit_card_parent_path(@child)
    assert_equal I18n.t('commands.refused.parent_changed'), flash[:alert]
    assert_equal @parent, @child.reload.parent
  end

  test 'a card or a parent the viewer cannot see is not found' do
    get edit_card_parent_path(@foreign)
    assert_response :not_found

    patch card_parent_path(@child), params: { parent_id: @foreign.id, original_parent_id: '' }
    assert_equal I18n.t('commands.refused.parent_missing'), flash[:alert]
    assert_nil @child.reload.parent
  end

  test 'the parent lists its children in order, and counts closures but not Done statuses' do
    done = card('Done, still open', state: statuses(:acme_plan_done).id)
    cancelled = card('Cancelled')
    [@child, done, cancelled].each { link(it, @parent) }
    Card::Close.call(card: cancelled, actor: users(:one), outcome: outcomes(:acme_wont_do))

    get card_path(@parent)

    assert_equal [@child.id, done.id, cancelled.id],
                 css_select('[data-child-id]').pluck('data-child-id')
    assert_select '[data-children-progress]',
                  text: I18n.t('cards.children.progress', closed: 1, total: 3)
    assert_select "a[href='#{edit_card_parent_path(@parent)}']", count: 0
  end

  test 'a card with no children shows no count, and a child links to its parent' do
    link(@child, @parent)
    get card_path(@child)

    assert_select '[data-children-progress]', count: 0
    assert_select "header a[href='#{card_path(@parent)}']", text: 'Improve booking'
  end

  # Posts what the undo bar on the page holds.
  def press_undo
    form = css_select('card-undo form').first
    fields = form.css('input').to_h { [it['name'], it['value']] }
    patch form['action'], params: fields.except('_method', 'authenticity_token')
  end

  test 'the page a parent was set on offers to undo it' do
    patch card_parent_path(@child), params: { parent_id: @parent.id, original_parent_id: '' }
    follow_redirect!
    press_undo

    assert_redirected_to card_path(@child)
    assert_nil @child.reload.parent_id
    follow_redirect!
    assert_select '[data-timeline-verb]', text: /#{I18n.t('cards.timeline.remove_parent_undo')}/
  end

  test 'an Undo refused after the page it is on has gone explains itself on the child' do
    patch card_child_path(@parent, @child), params: { original_parent_id: '' }
    follow_redirect!
    Card::Destroy.call(card: @parent, actor: users(:one),
                       title_digest: Card::Destroy.title_digest(@parent),
                       children_digest: Card::Destroy.children_digest(@parent))
    press_undo

    assert_redirected_to card_path(@child)
    assert_equal I18n.t('commands.refused.undo_link_changed'), flash[:alert]
  end

  test 'undoing on a card deleted meanwhile says so' do
    patch card_parent_path(@child), params: { parent_id: @parent.id, original_parent_id: '' }
    follow_redirect!
    @child.destroy!
    press_undo

    assert_redirected_to root_path
    assert_equal I18n.t('commands.refused.undo_card_gone'), flash[:alert]
  end

  test 'adding a child offers its Undo on the parent, and comes back there, even if it has gone' do
    patch card_child_path(@parent, @child), params: { original_parent_id: '' }
    follow_redirect!
    press_undo
    assert_redirected_to card_path(@parent)
    assert_nil @child.reload.parent_id

    patch card_child_path(@parent, @child), params: { original_parent_id: '' }
    follow_redirect!
    @child.destroy!
    press_undo
    assert_redirected_to card_path(@parent)
    assert_equal I18n.t('commands.refused.undo_card_gone'), flash[:alert]
  end

  test 'both timelines name the other card, even once it is deleted' do
    link(@child, @parent)
    delete card_path(@parent), params: { title_digest: Card::Destroy.title_digest(@parent),
                                         children_digest: Card::Destroy.children_digest(@parent) }
    get card_path(@child)

    assert_nil @child.reload.parent_id
    verbs = css_select('[data-timeline-verb]').map { it.text.squish }
    assert_equal ["#{I18n.t('cards.timeline.remove_parent')} Improve booking",
                  "#{I18n.t('cards.timeline.set_parent')} Improve booking"], verbs.first(2)
  end
end
