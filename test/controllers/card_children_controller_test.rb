# frozen_string_literal: true

require 'test_helper'

# Creating a child and adding an existing one. The rules are Card::CreateChild's and
# Card::SetParent's.
class CardChildrenControllerTest < ActionDispatch::IntegrationTest
  setup do
    @foreign = Card.create!(title: 'Booking abroad', type: :bug, creator: users(:two),
                            organisation: organisations(:globex))
    sign_in_as(users(:one))
    @project = Project.create!(name: 'Mag', organisation: organisations(:acme),
                               default_workflow: workflows(:acme_editorial))
    @parent = card('Improve booking', project: @project, type: :chore)
  end

  def card(title, type: :feature, **)
    Card.create!(title:, type:, creator: users(:one), organisation: organisations(:acme), **)
  end

  def link(child, parent) = Card::SetParent.call(card: child, actor: users(:one), parent:)
  def offered = css_select('a[id^="candidate-"]').map { it['id'].delete_prefix('candidate-') }

  test "the form starts from the parent's project, workflow and type, unassigned" do
    get new_card_child_path(@parent)

    assert_select 'select[name="card[project_id]"] option[selected]', text: 'Mag'
    assert_select 'input[name="card[type]"][checked][value=chore]'
    # The project's default workflow is the blank option.
    assert_select 'select[name="card[starting_workflow_id]"] option[value=""]',
                  text: workflows(:acme_editorial).name
    # The script keeps it, by name, in another project that offers it.
    assert_select 'select[name="card[starting_workflow_id]"][data-chosen=?]',
                  workflows(:acme_editorial).id
    assert_select 'select[name="card[assignee_id]"]', count: 0
    assert_select 'select[name="place"]', count: 0
    # Its parent's organisation is not a choice.
    assert_select 'select[name="card[project_id]"] option' do |options|
      assert_equal [organisations(:acme).id], options.pluck('data-organisation-id').uniq
    end
  end

  test "the form keeps the parent's workflow when it is not the project's default" do
    other = workflows(:acme_delivery)
    ProjectWorkflow.create!(project: @project, workflow: other)
    parent = card('On delivery', project: @project, starting_workflow_id: other.id)

    get new_card_child_path(parent)

    assert_select 'select[name="card[starting_workflow_id]"] option[selected][value=?]', other.id
  end

  test 'creating another goes back to the form, as the child just made' do
    post card_children_path(@parent), params: { another: '1', card: {
      title: 'Booking form', type: 'bug', project_id: ''
    } }
    follow_redirect!

    assert_equal new_card_child_path(@parent), path
    assert_equal I18n.t('flash.cards.child_created', child: 'Booking form'), flash[:notice]
    assert_select 'select[name="card[project_id]"] option[selected]', text: 'No project'
    assert_select 'input[name="card[type]"][checked][value=bug]'
    assert_select 'input[name=another][checked]'
  end

  test 'creates the child, whatever organisation the post names' do
    post card_children_path(@parent), params: { card: {
      title: 'Booking form', type: 'feature', organisation_id: organisations(:personal_one).id
    } }

    assert_redirected_to card_path(@parent)
    child = @parent.children.sole
    assert_equal organisations(:acme), child.organisation
    assert_equal I18n.t('flash.cards.child_created', child: 'Booking form'), flash[:notice]
  end

  test 'an invalid child shows the form again with what was typed' do
    post card_children_path(@parent), params: { card: { title: '', type: 'bug',
                                                        description: 'Half written' } }

    assert_response :unprocessable_content
    assert_select 'textarea', text: 'Half written'
    assert_select 'main ul li'
    assert_empty @parent.children
  end

  test 'a parent that became a child meanwhile shows the form again, with the reason' do
    link(@parent, card('Top'))
    post card_children_path(@parent), params: { card: { title: 'Booking form', type: 'bug' } }

    assert_response :unprocessable_content
    assert_select 'textarea[name="card[title]"]', text: 'Booking form'
    assert_select 'main ul li', text: I18n.t('commands.refused.parent_is_a_child',
                                             parent: 'Improve booking')
  end

  test 'a refused card is named, and the search is kept' do
    link(card('Its child'), child = card('Booking form'))
    patch card_child_path(@parent, child), params: { original_parent_id: '', q: 'booking' }

    assert_redirected_to search_card_children_path(@parent, q: 'booking')
    assert_equal I18n.t('cards.child.refused.parent_has_children', child: 'Booking form'),
                 flash[:alert]
  end

  test 'offers cards that can be a child, naming the parent each would leave' do
    under_another = card('Booking emails')
    link(under_another, other = card('Rework emails'))
    link(card('Booking form'), @parent)
    free = card('Booking reminders')

    get search_card_children_path(@parent, q: 'booking')

    assert_equal [under_another.id, free.id].sort, offered.sort
    assert_not_includes offered, other.id
    assert_select "#candidate-#{under_another.id}-detail", text: /Rework emails/
    assert_select "#choose-#{under_another.id}", text: I18n.t('cards.child.move_here')
  end

  test 'adds an existing card, and moves one from another parent only if it is still there' do
    child = card('Booking form')
    link(child, elsewhere = card('Rework emails'))

    patch card_child_path(@parent, child), params: { original_parent_id: '' }
    assert_redirected_to search_card_children_path(@parent)
    assert_equal elsewhere, child.reload.parent

    patch card_child_path(@parent, child), params: { original_parent_id: elsewhere.id }
    assert_redirected_to card_path(@parent)
    assert_equal @parent, child.reload.parent
  end

  test 'a card the viewer cannot see is not found, as a parent or a child' do
    get new_card_child_path(@foreign)
    assert_response :not_found
    patch card_child_path(@parent, @foreign), params: { original_parent_id: '' }
    assert_response :not_found
  end

  test 'a child is offered neither, and told why' do
    link(child = card('Booking form'), @parent)
    why = I18n.t('cards.children.is_a_child')

    [card_path(child), new_card_child_path(child), search_card_children_path(child)].each do |path|
      get path
      assert_select 'main p', text: why
      assert_select "a[href='#{new_card_child_path(child)}']", count: 0
      assert_select "form[action='#{card_children_path(child)}']", count: 0
    end
  end

  test 'reorders for the script with no body, or the reason, and for a plain form by a redirect' do
    one, two = %w[One Two].map { |title| card(title).tap { link(it, @parent) } }
    path = reorder_card_child_path(@parent, two)

    patch path, params: { before_card_id: one.id }, headers: { 'X-Sync-Request' => '1' }
    assert_response :no_content
    assert_equal [two, one], @parent.children.in_child_order.to_a

    patch path, params: { before_card_id: @parent.id }, headers: { 'X-Sync-Request' => '1' }
    assert_response :unprocessable_content
    assert_equal I18n.t('commands.refused.anchor_moved'), response.body

    patch path, params: { after_card_id: one.id }
    assert_redirected_to card_path(@parent, anchor: 'children')
    assert_equal [one, two], @parent.children.in_child_order.to_a
  end
end
