# frozen_string_literal: true

require 'test_helper'
require 'test_helpers/api_test_helper'
require 'test_helpers/query_count_helper'

# Naming a card by its number over the API. What a number means is CardNumber's.
class ApiCardNumbersTest < ActionDispatch::IntegrationTest
  include ApiTestHelper
  include QueryCountHelper

  setup do
    @project = project('Codaset')
    @card = card('One')
  end

  def project(name, organisation: organisations(:acme)) = Project.create!(name:, organisation:)

  def card(title, project: @project, creator: @operator)
    Card.create!(title:, type: :bug, creator:, project:, organisation: project.organisation)
  end

  def resolve(ref, expect: :ok)
    get('/api/v1/cards/resolve', params: { ref: }, headers:)
    assert_api_response expect
    response.parsed_body['data']&.map { it.values_at('id', 'number') }
  end

  test 'a card shows its number and its parent’s, and is found by any it has had' do
    child = card('Child')
    Card::SetParent.call(card: child, actor: @operator, parent: @card)
    get("/api/v1/cards/#{child.id}", headers:)
    assert_api_response :ok
    assert_equal %w[CODA-2 CODA-1], response.parsed_body['data'].values_at('number',
                                                                           'parent_number')

    assert_equal [[@card.id, 'CODA-1']], resolve('coda-1')
    Card::Relocate.call(card: @card, actor: @operator, project: project('Hue'))
    assert_equal [[@card.id, 'HUE-1']], resolve('CODA-1')
    resolve('CODA-3', expect: :not_found)
  end

  test 'a number two organisations use has both as candidates, and only ones in sight' do
    theirs = card('Theirs', project: project('Codaset', organisation: organisations(:globex)),
                            creator: users(:two))
    assert_equal [@card.id], resolve('CODA-1').map(&:first)

    OrganisationMembership.create!(user: @operator, organisation: organisations(:globex))
    assert_equal [@card.id, theirs.id].sort, resolve('CODA-1').map(&:first).sort
  end

  test 'a preview shows the number a card has, and none for one it would give' do
    write = lambda do |path, **body|
      post("/api/v1/cards#{path}", params: { dataset_id: @dataset.id, **body }, as: :json,
                                   headers: headers.merge('Idempotency-Key' => SecureRandom.uuid))
      response.parsed_body['data']['number']
    end
    hue = project('Hue')
    relocate = { project_id: hue.id, expected_history_seq: @card.reload.history_seq }
    create = { title: 'Two', type: 'bug', organisation_id: @project.organisation_id,
               project_id: @project.id }

    assert_equal 'CODA-1', write.call("/#{@card.id}/assign", original_assignee_id: nil,
                                                             assignee_id: nil, dry_run: true)
    assert_nil write.call("/#{@card.id}/relocate", **relocate, dry_run: true)
    assert_nil write.call('', **create, dry_run: true)
    assert_equal 'CODA-2', write.call('', **create)
    assert_equal 'HUE-1', write.call("/#{@card.id}/relocate", **relocate)
  end

  test 'a card in no project has none, a project shows its code, and more cost no more queries' do
    Card.create!(title: 'Loose', type: :bug, creator: @operator,
                 organisation: @project.organisation)
    get('/api/v1/cards', headers:)
    assert_equal ['CODA-1', nil],
                 response.parsed_body['data'].pluck('number').sort_by(&:to_s).reverse
    get('/api/v1/projects', headers:)
    assert_api_response :ok
    assert_includes response.parsed_body['data'].pluck('code'), 'CODA'

    before = count_queries { get('/api/v1/cards', headers:) }
    3.times { |n| Card::SetParent.call(card: card("Child #{n}"), actor: @operator, parent: @card) }
    get('/api/v1/cards', headers:)
    with_parents = count_queries { get('/api/v1/cards', headers:) }
    5.times { |n| Card::SetParent.call(card: card("More #{n}"), actor: @operator, parent: @card) }
    assert_equal(with_parents, count_queries { get('/api/v1/cards', headers:) })
    assert_operator with_parents - before, :<=, 3
  end
end
