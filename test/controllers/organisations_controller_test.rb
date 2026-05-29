# frozen_string_literal: true

require 'test_helper'

class OrganisationsControllerTest < ActionDispatch::IntegrationTest
  fixture 'default'

  setup do
    sign_in_as(fixture.user_one)
  end

  test 'edit renders for a member of the organisation' do
    get edit_organisation_path(fixture.organisation_one)

    assert_response :success
  end

  test 'edit 404s for organisations the user is not a member of' do
    get edit_organisation_path(fixture.organisation_two)

    assert_response :not_found
  end

  test 'update renames the organisation and flashes the update notice' do
    patch organisation_path(fixture.organisation_one),
          params: { organisation: { name: 'Renamed Co' } }

    assert_redirected_to organisations_path
    assert_equal 'Renamed Co', fixture.organisation_one.reload.name
    assert_equal I18n.t('flash.organisations.update.notice'), flash[:notice]
  end

  test 'update with a blank name re-renders edit without persisting' do
    patch organisation_path(fixture.organisation_one),
          params: { organisation: { name: '' } }

    assert_response :unprocessable_entity
    assert_equal 'Acme', fixture.organisation_one.reload.name
  end

  test 'destroy deletes the org with its projects, cards, memberships, and flashes the notice' do
    project = Project.create!(name: 'Onboarding', organisation: fixture.organisation_one)
    card = Card.create!(title: 'Plan onboarding', type: :feature, creator: fixture.user_one,
                        organisation_id: fixture.organisation_one.id)

    delete organisation_path(fixture.organisation_one)

    assert_redirected_to organisations_path
    assert_nil Organisation.find_by(id: fixture.organisation_one.id)
    assert_nil Project.find_by(id: project.id)
    assert_nil Card.find_by(id: card.id)
    assert_empty OrganisationMembership.where(organisation_id: fixture.organisation_one.id)
    assert_equal I18n.t('flash.organisations.destroy.notice'), flash[:notice]
  end

  test 'destroy 404s for organisations the user is not a member of' do
    delete organisation_path(fixture.organisation_two)

    assert_response :not_found
    assert Organisation.exists?(fixture.organisation_two.id)
  end
end
