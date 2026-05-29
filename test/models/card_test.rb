# frozen_string_literal: true

require 'test_helper'

class CardTest < ActiveSupport::TestCase
  fixture 'default'

  test 'rejects an organisation_id the current user is not a member of' do
    Current.set(session: fixture.user_one.sessions.create!) do
      card = Card.new(title: 'x', type: :feature, creator: fixture.user_one,
                      organisation_id: fixture.organisation_two.id)

      assert_not_predicate card, :valid?
      assert card.errors.added?(:organisation_id, :unauthorised)
    end
  end

  test 'accepts an organisation_id the current user is a member of' do
    Current.set(session: fixture.user_one.sessions.create!) do
      card = Card.new(title: 'x', type: :feature, creator: fixture.user_one,
                      organisation_id: fixture.organisation_one.id)

      assert_predicate card, :valid?
    end
  end

  test 'skips the membership check when no user is signed in (jobs/console)' do
    Current.set(session: nil) do
      card = Card.new(title: 'x', type: :feature, creator: fixture.user_two,
                      organisation_id: fixture.organisation_two.id)

      assert_predicate card, :valid?
    end
  end

  test 'is valid with no organisation and no project' do
    card = Card.new(title: 'Loose card', type: :feature, creator: fixture.user_one)
    assert_predicate card, :valid?
  end

  test 'is valid when organisation matches the project organisation' do
    project = Project.create!(name: 'Site relaunch', organisation: fixture.organisation_one)
    card = Card.new(
      title: 'Card on project',
      type: :feature,
      creator: fixture.user_one,
      organisation: fixture.organisation_one,
      project: project
    )
    assert_predicate card, :valid?
  end

  test 'is invalid when a project is selected without an organisation' do
    project = Project.create!(name: 'Marketing site', organisation: fixture.organisation_one)
    card = Card.new(title: 'Orphan project', type: :feature, creator: fixture.user_one,
                    project: project)

    assert_not card.valid?
    assert_includes card.errors[:project], 'requires an organisation to be selected'
  end

  test 'is invalid when project belongs to a different organisation' do
    project = Project.create!(name: 'Globex roadmap', organisation: fixture.organisation_two)
    card = Card.new(
      title: 'Cross-org card',
      type: :feature,
      creator: fixture.user_one,
      organisation: fixture.organisation_one,
      project: project
    )

    assert_not card.valid?
    assert_includes card.errors[:project], 'must belong to the selected organisation'
  end
end
