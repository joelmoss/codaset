# frozen_string_literal: true

require 'test_helper'

class CardsControllerTest < ActionDispatch::IntegrationTest
  fixture 'default'

  setup do
    sign_in_as(fixture.user_one)
    @card = Card.create!(title: 'Plan onboarding')
  end

  test 'edit form renders the state select with the current state preselected' do
    @card.transition_to!('plan:todo')

    get edit_card_path(@card)

    assert_response :success
    assert_match(/select[^>]+name="card\[state\]"/, response.body)
    assert_match(/<option selected="selected" value="plan:todo"/, response.body)
  end

  test 'update transitions the card when state changes' do
    assert_difference -> { @card.transitions.count }, 1 do
      patch card_path(@card), params: { card: { title: @card.title, state: 'dev:doing' } }
    end

    assert_redirected_to cards_path
    assert_equal 'dev:doing', @card.reload.current_state
    assert_equal({ 'actor_id' => fixture.user_one.id }, @card.current_transition.metadata)
  end

  test 'update does not record a transition when the state is unchanged' do
    @card.transition_to!('dev:todo')

    assert_no_difference -> { @card.transitions.count } do
      patch card_path(@card),
            params: { card: { title: 'Renamed', state: @card.current_state } }
    end

    assert_equal 'Renamed', @card.reload.title
    assert_equal 'dev:todo', @card.current_state
  end

  test 'update reports an invalid transition without persisting either change' do
    @card.transition_to!('closed:complete')

    assert_no_difference -> { @card.transitions.count } do
      patch card_path(@card), params: { card: { title: 'Renamed', state: 'plan:doing' } }
    end

    assert_response :unprocessable_entity
    assert_equal 'closed:complete', @card.reload.current_state
    assert_not_equal 'Renamed', @card.title
  end

  test 'update keeps the existing state when the model fails to save' do
    assert_no_difference -> { @card.transitions.count } do
      patch card_path(@card), params: { card: { title: '', state: 'plan:doing' } }
    end

    assert_response :unprocessable_entity
    assert_equal 'triage', @card.reload.current_state
  end
end
