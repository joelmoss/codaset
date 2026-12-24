# frozen_string_literal: true

require 'test_helper'
require 'test_helpers/api_test_helper'

# Dependencies over the API. The rules are the commands'.
class ApiCardDependenciesTest < ActionDispatch::IntegrationTest
  include ApiTestHelper

  setup do
    @card = card('Booking form')
    @blockers = %w[Picker Calendar].map { card(it) }
  end

  def card(title, creator: @operator, organisation: organisations(:acme))
    Card.create!(organisation:, creator:, type: :bug, title:, state: (
      statuses(:acme_plan_todo).id if organisation == organisations(:acme)))
  end

  def add(card, blocker, expect: :ok, key: SecureRandom.uuid, **body)
    write(:post, "#{card.id}/blockers", expect:, key:, blocker_id: blocker.id, **body)
  end

  def remove(card, blocker, expect: :ok)
    write(:delete, "#{card.id}/blockers/#{blocker.id}", expect:)
  end

  def write(method, path, expect:, key: SecureRandom.uuid, **body)
    public_send(method, "/api/v1/cards/#{path}",
                params: body.merge(dataset_id: @dataset.id), as: :json,
                headers: headers.merge('Idempotency-Key' => key))
    assert_api_response expect
  end

  def read(path)
    get("/api/v1/cards#{path}", headers:)
    assert_api_response :ok
    response.parsed_body
  end

  test 'reads both sides, page by page, with totals over them all' do
    @blockers.each { add(@card, it) }
    Card::Close.call(card: @blockers.first, actor: @operator, outcome: outcomes(:acme_wont_do))

    page = read("/#{@card.id}/blockers?limit=1")
    rest = read("/#{@card.id}/blockers?limit=1&cursor=#{CGI.escape(page['next_cursor'])}")
    assert_equal(@blockers.map(&:id).sort, [page, rest].flat_map { it['data'].pluck('id') })
    assert_nil rest['next_cursor']
    assert_equal [2, 1, 0], read("/#{@card.id}")['data']
      .values_at('blocker_count', 'open_blocker_count', 'blocked_card_count')
    assert_equal [@card.id], read("/#{@blockers.last.id}/blocked-cards")['data'].pluck('id')
    assert_equal 1, read("/#{@blockers.last.id}")['data']['blocked_card_count']
  end

  test 'filters a list by blocked or not' do
    add(@card, @blockers.first)

    blocked = read('?blocked=true')['data'].sole
    assert_equal [@card.id, 1], blocked.values_at('id', 'open_blocker_count')
    assert_equal @blockers.map(&:id).sort, read('?blocked=false')['data'].pluck('id').sort
    get('/api/v1/cards?blocked=maybe', headers:)
    assert_api_response :unprocessable_content
  end

  test 'adds once however often it is repeated, never as a preview, and undoes it' do
    assert_no_difference(['CardDependency.count', 'CardEvent.count']) do
      add(@card, @blockers.first, dry_run: true)
    end
    assert_difference('CardDependency.count', 1) do
      2.times { add(@card, @blockers.first, key: 'once') }
    end
    token = response.parsed_body['undo_token']

    undone = write(:post, "#{@card.id}/undo", expect: :ok, undo_token: token)
    assert_equal ['blocker_undone'], undone['effects'].pluck('code')
    assert_equal 0, undone.dig('data', 'blocker_count')
    stale = write(:post, "#{@card.id}/undo", expect: :conflict, undo_token: token)
    assert_equal 'undo_linked_card_changed', stale.dig('error', 'code')
  end

  test 'a loop, a repeat and a stale removal each say which they are' do
    add(@card, @blockers.first)

    loop_error = add(@blockers.first, @card, expect: :unprocessable_content)
    assert_equal 'dependency_loop', loop_error.dig('error', 'code')
    repeat = add(@card, @blockers.first, expect: :unprocessable_content)
    assert_equal 'already_blocks', repeat.dig('error', 'code')
    remove(@card, @blockers.first)
    stale = remove(@card, @blockers.first, expect: :conflict)
    assert_equal 'not_blocked_by', stale.dig('error', 'code')
  end

  test 'an action says beforehand that it needs a person' do
    child = card('Child')
    Card::SetParent.call(card: child, actor: @operator, parent: @card)
    needing = lambda do
      read("/#{@card.id}")['data']['actions'].select { it['needs_confirmation'] }
                                             .map { it.values_at('verb', 'status_id') }
    end
    doing = statuses(:acme_plan_doing)
    assert_equal [['close', nil]], needing.call

    add(@card, @blockers.first)
    assert_equal [['advance', doing.id], ['close', nil], ['move', doing.id],
                  ['move', statuses(:acme_build_doing).id]].to_set, needing.call.to_set
    Card::Move.call(card: @card, actor: @operator, to: doing, confirmed: nil).then do |asked|
      assert_equal :confirmation_needed, asked.reason
    end
  end

  test 'a card out of sight is not found, and a read only credential changes nothing' do
    hidden = card('Hidden', creator: users(:two), organisation: organisations(:globex))
    add(@card, hidden, expect: :not_found)
    remove(@card, hidden, expect: :not_found)
    get("/api/v1/cards/#{hidden.id}/blockers", headers:)
    assert_api_response :not_found

    configure('DOGFOOD_API_SCOPES' => 'read')
    add(@card, @blockers.first, expect: :forbidden)
    remove(@card, @blockers.first, expect: :forbidden)
    read("/#{@card.id}/blockers")
  end
end
