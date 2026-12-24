# frozen_string_literal: true

require 'test_helper'
require 'test_helpers/api_test_helper'

# Related cards over the API. The rules are the commands'.
class ApiCardRelationsTest < ActionDispatch::IntegrationTest
  include ApiTestHelper

  setup { @one, @two = %w[One Two].map { card(it) } }

  def card(title, creator: @operator, organisation: organisations(:acme))
    Card.create!(organisation:, creator:, type: :bug, title:)
  end

  def write(method, path, expect: :ok, key: SecureRandom.uuid, **body)
    public_send(method, "/api/v1/cards/#{path}", params: body.merge(dataset_id: @dataset.id),
                                                 headers: headers.merge('Idempotency-Key' => key),
                                                 as: :json)
    assert_api_response expect
  end

  def add(card, related, **) = write(:post, "#{card.id}/related", related_id: related.id, **)
  def remove(card, related, **) = write(:delete, "#{card.id}/related/#{related.id}", **)

  def read(path)
    get("/api/v1/cards/#{path}", headers:)
    assert_api_response :ok
    response.parsed_body['data']
  end

  test 'links once, is read from both cards, and is undone' do
    add(@one, @two, dry_run: true)
    added = Array.new(2) { add(@one, @two, key: 'once') }.last
    assert_equal 1, CardRelation.count
    assert_equal [@two.id], read("#{@one.id}/related").pluck('id')
    assert_equal [@one.id], read("#{@two.id}/related").pluck('id')
    assert_equal 1, read(@two.id)['related_count']

    undone = write(:post, "#{@one.id}/undo", undo_token: added['undo_token'])
    assert_equal ['related_undone'], undone['effects'].pluck('code')
    assert_equal 0, undone.dig('data', 'related_count')
  end

  test 'the reverse is a repeat, and a stale removal a conflict' do
    add(@one, @two)
    assert_equal 'already_related',
                 add(@two, @one, expect: :unprocessable_content).dig('error', 'code')
    remove(@two, @one)
    assert_equal 'not_related', remove(@one, @two, expect: :conflict).dig('error', 'code')
  end

  test 'a card out of sight is not found, and a read only credential changes nothing' do
    hidden = card('Hidden', creator: users(:two), organisation: organisations(:globex))
    add(@one, hidden, expect: :not_found)
    remove(@one, hidden, expect: :not_found)
    configure('DOGFOOD_API_SCOPES' => 'read')
    add(@one, @two, expect: :forbidden)
    remove(@one, @two, expect: :forbidden)
    assert_empty read("#{@one.id}/related")
  end
end
