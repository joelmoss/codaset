# frozen_string_literal: true

require 'test_helper'
require 'test_helpers/api_test_helper'

# Working through a parent over the API. Which child is next is Card::NextChild's.
class ApiNextChildTest < ActionDispatch::IntegrationTest
  include ApiTestHelper

  setup do
    @parent, @one, @two = %w[Parent One Two].map do |title|
      Card.create!(organisation: organisations(:acme), creator: @operator, type: :bug, title:)
    end
    [@one, @two].each { Card::SetParent.call(card: it, actor: @operator, parent: @parent) }
  end

  def eligible(status = @one.status, **)
    [{ workflow_id: status.workflow_id, status_ids: [status.id], ** }]
  end

  def send_next(path = '', expect: :ok, key: nil, eligible: self.eligible, **body)
    sent = headers.merge({ 'Idempotency-Key' => key }.compact)
    post("/api/v1/cards/#{@parent.id}/next-child#{path}",
         params: { dataset_id: @dataset.id, eligible:, **body }, headers: sent, as: :json)
    assert_api_response expect
  end

  def claim(child, key: SecureRandom.uuid, **) = send_next('/claim', key:, child_id: child.id, **)

  test 'finds the next child, claims it once, and leaves it where it was' do
    status = @one.status
    assert_equal @one.id, send_next.dig('data', 'id')
    claim(@one, dry_run: true)
    assert_nil @one.reload.assignee_id

    first, again = Array.new(2) { claim(@one, key: 'once') }
    assert_equal first, again
    assert_equal [@operator, status], [@one.reload.assignee, @one.status]

    found = send_next
    assert_equal [@two.id, [['assigned', 1]]],
                 [found.dig('data', 'id'), found['skipped'].map { it.values_at('reason', 'count') }]
    assert_equal 'next_child_changed', claim(@one, expect: :conflict).dig('error', 'code')
  end

  test 'says why nothing can be taken, and which workflows were left out' do
    todo = statuses(:acme_plan_todo)
    other = todo.workflow_id == @one.status.workflow_id ? bug_triage.entry_status : todo
    found = send_next(eligible: eligible(other))

    assert_nil found['data']
    assert_equal([['workflow_not_given', 2]],
                 found['skipped'].map { it.values_at('reason', 'count') })
    assert_equal [@one.status.workflow_id], found['workflows_not_given'].pluck('id')
  end

  test 'a wrong status is not found, and a workflow given twice is refused' do
    send_next(expect: :not_found, eligible: eligible(start_status_id: SecureRandom.uuid))
    error = send_next(expect: :unprocessable_content, eligible: eligible * 2)['error']
    assert_equal 'workflow_repeated', error['code']
    claim(@one, expect: :unprocessable_content, eligible: eligible * 2)
  end

  test 'ids match in either case' do
    upper = eligible.map { |e| e.merge(status_ids: e[:status_ids].map(&:upcase)) }
    assert_equal @one.id, send_next(eligible: upper).dig('data', 'id')
  end

  test 'a read only credential can find a card but not claim one' do
    configure('DOGFOOD_API_SCOPES' => 'read')
    assert_equal @one.id, send_next.dig('data', 'id')
    claim(@one, expect: :forbidden)
    assert_nil @one.reload.assignee_id
  end
end
