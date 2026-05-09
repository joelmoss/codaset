# frozen_string_literal: true

require 'test_helper'

class CardTest < ActiveSupport::TestCase
  fixture 'default'

  test 'rejects an organisation_id the current user is not a member of' do
    Current.set(session: fixture.user_one.sessions.create!) do
      card = Card.new(title: 'x', creator: fixture.user_one,
                      organisation_id: fixture.organisation_two.id)

      assert_not_predicate card, :valid?
      assert card.errors.added?(:organisation_id, :unauthorised)
    end
  end

  test 'accepts an organisation_id the current user is a member of' do
    Current.set(session: fixture.user_one.sessions.create!) do
      card = Card.new(title: 'x', creator: fixture.user_one,
                      organisation_id: fixture.organisation_one.id)

      assert_predicate card, :valid?
    end
  end

  test 'skips the membership check when no user is signed in (jobs/console)' do
    Current.set(session: nil) do
      card = Card.new(title: 'x', creator: fixture.user_two,
                      organisation_id: fixture.organisation_two.id)

      assert_predicate card, :valid?
    end
  end
end
