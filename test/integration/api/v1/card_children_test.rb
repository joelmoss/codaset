# frozen_string_literal: true

require 'test_helper'
require 'test_helpers/api_test_helper'

# Parents and children over the API. The rules are the commands'.
class ApiCardChildrenTest < ActionDispatch::IntegrationTest
  include ApiTestHelper

  setup do
    @parent = card('Improve booking')
    @children = %w[One Two Three].map { |title| card(title).tap { link(it, @parent) } }
  end

  def card(title, creator: @operator, organisation: organisations(:acme))
    Card.create!(organisation:, creator:, type: :bug, title:)
  end

  def link(card, parent) = Card::SetParent.call(card:, actor: @operator, parent:)

  def write(card, path, expect: :ok, key: SecureRandom.uuid, **body)
    post "/api/v1/cards/#{card.id}/#{path}", params: body.merge(dataset_id: @dataset.id),
                                             headers: headers.merge('Idempotency-Key' => key),
                                             as: :json
    assert_api_response expect
  end

  def read(path)
    get("/api/v1/cards#{path}", headers:)
    assert_api_response :ok
  end

  def order = @parent.children.in_child_order.pluck(:title)

  test 'reads the parent, the children in their order across pages, and progress over them all' do
    Card::ReorderChild.call(card: @parent, actor: @operator, child_id: @children.last.id,
                            before: @children.first.id)
    Card::Close.call(card: @children.first, actor: @operator, outcome: outcomes(:acme_wont_do))

    first = read("/#{@parent.id}/children?limit=2")
    assert_equal %w[Three One], first['data'].pluck('title')
    rest = read("/#{@parent.id}/children?limit=2&cursor=#{CGI.escape(first['next_cursor'])}")
    assert_equal [['Two'], nil], [rest['data'].pluck('title'), rest['next_cursor']]

    assert_equal [3, 1, nil], read("/#{@parent.id}")['data']
      .values_at('child_count', 'closed_child_count', 'parent_id')
    assert_equal [@parent.id, 'Improve booking'],
                 read("/#{@children.last.id}")['data'].values_at('parent_id', 'parent')
  end

  test 'a list can leave children out' do
    assert_equal 4, read('?view=open')['data'].size
    assert_equal [@parent.id], read('?view=open&children=hidden')['data'].pluck('id')
    get('/api/v1/cards?children=shown', headers:)
    assert_api_response :unprocessable_content
  end

  test 'creates a child once however often the request is repeated, and not at all as a preview' do
    body = { title: 'Four', type: 'bug' }
    assert_no_difference(['Card.count', 'CardEvent.count']) do
      write(@parent, 'children', expect: :created, dry_run: true, **body)
    end
    assert_difference('Card.count', 1) do
      2.times { write(@parent, 'children', expect: :created, key: 'four', **body) }
    end

    data = response.parsed_body['data']
    assert_equal [@parent.id, nil], data.values_at('parent_id', 'assignee_id')
    assert_equal 1, Card.find(data['id']).events.where(action: 'set_parent').count
    error = write(@children.first, 'children', expect: :unprocessable_content, **body)
    assert_equal 'parent_is_a_child', error.dig('error', 'code')
  end

  test 'a child starts in the parent project unless another, or none, is named' do
    project = Project.create!(name: 'Website', organisation: organisations(:acme))
    @parent.update!(project:)
    assert_equal project.id,
                 write(@parent, 'children', expect: :created, title: 'In it').dig('data',
                                                                                  'project_id')
    assert_nil write(@parent, 'children', expect: :created, title: 'Out of it', type: 'bug',
                                          project_id: nil).dig('data', 'project_id')
    foreign = Project.create!(name: 'Theirs', organisation: organisations(:globex))
    write(@parent, 'children', expect: :not_found, title: 'No', type: 'bug',
                               project_id: foreign.id)
  end

  test 'undoing a removal after the parent was deleted is a conflict' do
    child = @children.first
    removed = write(child, 'parent', original_parent_id: @parent.id, parent_id: nil)
    @parent.reload.destroy!

    gone = write(child, 'undo', expect: :conflict, undo_token: removed['undo_token'])
    assert_equal 'undo_parent_gone', gone.dig('error', 'code')
  end

  test 'changes a parent that has not changed since it was read, and undoes it' do
    other = card('Improve checkout')
    child = @children.second
    stale = write(child, 'parent', expect: :conflict, original_parent_id: nil, parent_id: other.id)
    assert_equal 'parent_changed', stale.dig('error', 'code')

    changed = write(child, 'parent', original_parent_id: @parent.id, parent_id: other.id)
    assert_equal other.id, changed.dig('data', 'parent_id')
    undone = write(child, 'undo', undo_token: changed['undo_token'])
    assert_equal ['parent_undone'], undone['effects'].pluck('code')
    assert_equal %w[One Two Three], order
    again = write(child, 'undo', expect: :conflict, undo_token: changed['undo_token'])
    assert_equal 'undo_link_changed', again.dig('error', 'code')

    write(child, 'parent', original_parent_id: @parent.id, parent_id: nil)
    assert_nil child.reload.parent_id
  end

  test 'reorders by the child to go before or after' do
    write(@parent, 'children/reorder', child_id: @children.last.id, before_id: @children.first.id)
    assert_equal %w[Three One Two], order
    write(@parent, 'children/reorder', child_id: @children.last.id, after_id: @children.second.id)
    assert_equal %w[One Two Three], order
    write(@parent, 'children/reorder', expect: :unprocessable_content, child_id: @children.last.id)
  end

  test 'a card the caller cannot see is not found, whichever end of the link it is' do
    hidden = card('Hidden', creator: users(:two), organisation: organisations(:globex))
    write(@parent, 'parent', expect: :not_found, original_parent_id: nil, parent_id: hidden.id)
    write(hidden, 'parent', expect: :not_found, original_parent_id: nil, parent_id: @parent.id)
    get("/api/v1/cards/#{hidden.id}/children", headers:)
    assert_api_response :not_found
  end

  test 'a read only credential can read children and change nothing' do
    configure('DOGFOOD_API_SCOPES' => 'read')
    read("/#{@parent.id}/children")
    write(@parent, 'children', expect: :forbidden, title: 'Four', type: 'bug')
    write(@parent, 'children/reorder', expect: :forbidden, child_id: @children.last.id,
                                       before_id: @children.first.id)
    write(@children.first, 'parent', expect: :forbidden, original_parent_id: @parent.id,
                                     parent_id: nil)
  end
end
