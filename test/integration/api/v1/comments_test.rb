# frozen_string_literal: true

require 'test_helper'
require 'test_helpers/api_test_helper'

class ApiCommentsTest < ActionDispatch::IntegrationTest
  include ApiTestHelper

  setup do
    @card = Card.create!(organisation: organisations(:acme), creator: @operator, type: :bug,
                         title: 'Plan', state: statuses(:acme_plan_todo).id)
    @path = "/api/v1/cards/#{@card.id}/comments"
  end

  test 'a comments-only writer can preview and retry a single attributed reply' do
    configure('DOGFOOD_API_SCOPES' => 'read,comments:write')
    reply = { body: 'Good news', key: 'reply', expect: :created }
    preview = write(:post, **reply, dry_run: true)
    assert_equal 'Good news', preview.dig('data', 'body')
    assert_empty discussion
    posted = write(:post, **reply)
    assert_equal posted, write(:post, **reply)
    assert_equal posted['data'], discussion.sole
    assert_equal @operator.id, posted.dig('data', 'author', 'id')
    assert_equal ['add_comment', 'cli', posted.dig('data', 'id')],
                 activity.first.values_at('action', 'client', 'comment_id')
  end

  test 'editing requires the original body and retries recover the attributed edit' do
    comment = @card.comments.create!(author: @operator, body: 'Draft')
    path = "#{@path}/#{comment.id}"
    edit = { body: 'Ready', original_body: 'Draft', key: 'edit' }
    write(:patch, path, body: 'Ready', expect: :unprocessable_content)
    result = write(:patch, path, **edit)
    assert_equal result, write(:patch, path, **edit)
    assert_equal 'Ready', result.dig('data', 'body')
    assert_predicate result.dig('data', 'edited_at'), :present?
    write(:patch, path, body: 'Late', original_body: 'Draft', expect: :conflict)
    assert_equal result['data'], discussion.sole
    assert_equal %w[edit_comment cli], activity.first.values_at('action', 'client')
  end

  test 'deletion checks the current body and retries after the comment is gone' do
    comment = @card.comments.create!(author: @operator, body: 'Current')
    path = "#{@path}/#{comment.id}"
    write(:delete, path, original_body: 'Earlier', expect: :conflict)
    removal = { original_body: 'Current', key: 'remove' }
    deleted = write(:delete, path, **removal)
    assert_equal [comment.id, false], deleted['data'].values_at('id', 'editable')
    assert_equal deleted, write(:delete, path, **removal)
    assert_empty discussion
    assert_equal %w[delete_comment cli], activity.first.values_at('action', 'client')
    organisation_memberships(:one_acme).destroy!
    write(:delete, path, **removal, expect: :not_found)
  end

  test 'only the author can change a visible comment through its own card' do
    reply = @card.comments.create!(author: users(:two), body: 'Question')
    path = "#{@path}/#{reply.id}"
    other = @card.dup
    other.save!
    wrong_path = "/api/v1/cards/#{other.id}/comments/#{reply.id}"
    write(:patch, wrong_path, body: 'Oops', original_body: 'Question', expect: :not_found)
    write(:delete, "#{@path}/123", original_body: 'Question', expect: :not_found)
    denied = write(:patch, path, original_body: 'Question', body: 'Mine', expect: :forbidden)
    assert_equal 'not_comment_author', denied.dig('error', 'code')
    write(:delete, path, original_body: 'Question', expect: :forbidden)
    assert_equal 'Question', discussion.sole['body']
  end

  test 'discussion writes require comment scope and the observed dataset' do
    configure('DOGFOOD_API_SCOPES' => 'read,cards:write')
    write(:post, body: 'No access', expect: :forbidden)
    configure
    result = write(:post, body: 'Old view', dataset_id: SecureRandom.uuid, expect: :conflict)
    assert_equal 'stale_dataset', result.dig('error', 'code')
    assert_empty discussion
  end

  private

    def write(method, path = @path, expect: :ok, key: SecureRandom.uuid, **body)
      auth = headers.merge('Idempotency-Key' => key, 'X-Codaset-Client' => 'cli')
      params = { dataset_id: @dataset.id, **body }
      public_send(method, path, params:, headers: auth, as: :json)
      assert_api_response expect
      response.parsed_body
    end

    def discussion
      get(@path, headers:)
      assert_api_response :ok
      response.parsed_body['data']
    end

    def activity
      get("/api/v1/cards/#{@card.id}/activity", headers:)
      assert_api_response :ok
      response.parsed_body['data']
    end
end
