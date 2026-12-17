# frozen_string_literal: true

require 'application_system_test_case'
require 'test_helpers/api_test_helper'

class ApiCardWriteTest < ApplicationSystemTestCase
  include ApiTestHelper

  teardown { ApiCredential.delete_all }

  test 'a committed API edit reaches an open card with its operator and client' do
    card = Card.create!(title: 'Before', type: :feature, creator: @operator,
                        organisation: organisations(:acme))
    sign_in(page, @operator)
    visit card_path(card)
    assert_selector 'sync-stream[data-sync-status="live"]'
    assert_text 'Before'

    url = URI.join(page.current_url, "/api/v1/cards/#{card.id}")
    request = Net::HTTP::Patch.new(url, headers.merge('Idempotency-Key' => SecureRandom.uuid,
                                                      'X-Codaset-Client' => 'cli',
                                                      'Content-Type' => 'application/json'))
    request.body = { dataset_id: @dataset.id, changes: { title: 'From the terminal' },
                     originals: { title: 'Before' } }.to_json
    result = Net::HTTP.start(url.host, url.port) { it.request(request) }
    assert_equal '200', result.code
    assert_text 'From the terminal'
    assert_selector '[data-timeline-entry="edit"]', text: "#{@operator.email_address} via CLI"
  end
end
