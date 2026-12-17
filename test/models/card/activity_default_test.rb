# frozen_string_literal: true

require 'test_helper'

class Card::ActivityDefaultTest < ActiveSupport::TestCase
  # During a deploy the previous release still inserts cards without knowing the column.
  test 'a card inserted without activity_at gets the insert time' do
    user = users(:one)
    id = SecureRandom.uuid
    Card.connection.execute(<<~SQL.squish)
      INSERT INTO cards (id, creator_id, organisation_id, title, created_at, updated_at)
      VALUES (#{Card.connection.quote(id)}, #{Card.connection.quote(user.id)},
              #{Card.connection.quote(organisations(:acme).id)}, 'Old release',
              now(), now())
    SQL
    assert_in_delta Time.current, Card.find(id).activity_at, 1.minute
  end
end
