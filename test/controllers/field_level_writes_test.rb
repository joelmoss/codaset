# frozen_string_literal: true

require 'test_helper'

# The clobber matrix. Every writable field, in both directions: an untouched field must not
# overwrite someone else's concurrent edit, and a genuinely changed field must still be written.
#
# Both halves matter equally. Filtering too little loses data silently; filtering too much makes
# the form look broken, and both failures are invisible until someone notices their work is gone.
class FieldLevelWritesTest < ActionDispatch::IntegrationTest
  setup do
    sign_in_as(users(:one))
    @project = Project.create!(name: 'Onboarding', organisation: organisations(:acme))
    @card = Card.create!(title: 'Original title', type: :feature, description: 'Original body',
                         creator: users(:one), organisation_id: organisations(:acme).id,
                         project: @project, assignee: users(:one))
    move_card(@card, 'dev', 'todo')
  end

  # Values as the form renders them, which is what the browser sends back untouched.
  def baseline_for(card)
    Components::Card::Resource::Form::BASELINE_ATTRIBUTES.index_with do |attribute|
      card.public_send(attribute).to_s
    end
  end

  # A submit from a form rendered before `concurrent_change` ran.
  def stale_submit(overrides = {})
    form = baseline_for(@card)
    yield if block_given?

    patch card_path(@card), params: { card: form.merge(overrides).merge(_baseline: form) }
  end

  # --- Direction 1: an untouched field must not clobber a concurrent edit ------------------------

  test 'an untouched title does not revert a concurrent rename' do
    stale_submit(description: 'B rewrote the body') do
      @card.update!(title: 'A renamed it')
    end

    assert_response :redirect
    @card.reload
    assert_equal 'A renamed it', @card.title, "B's stale title overwrote A's rename"
    assert_equal 'B rewrote the body', @card.description
  end

  test 'an untouched description does not revert a concurrent edit' do
    stale_submit(title: 'B renamed it') do
      @card.update!(description: 'A rewrote the body')
    end

    @card.reload
    assert_equal 'A rewrote the body', @card.description
    assert_equal 'B renamed it', @card.title
  end

  test 'an untouched type does not revert a concurrent type change' do
    stale_submit(title: 'B renamed it') do
      @card.update!(type: :chore)
    end

    assert_predicate @card.reload, :chore?
  end

  test 'an untouched assignee does not revert a concurrent reassignment' do
    stale_submit(title: 'B renamed it') do
      @card.update!(assignee: users(:two))
    end

    assert_equal users(:two), @card.reload.assignee
  end

  test 'an untouched assignee does not revert a concurrent UNassignment' do
    # The nil direction is the one a naive implementation breaks: "" is falsy-looking but is
    # exactly what the select submits, so it has to compare equal to a nil baseline rendered as "".
    stale_submit(title: 'B renamed it') do
      @card.update!(assignee: nil)
    end

    assert_nil @card.reload.assignee
  end

  test 'an untouched project does not revert a concurrent project change' do
    other = Project.create!(name: 'Roadmap', organisation: organisations(:acme))

    stale_submit(title: 'B renamed it') do
      @card.update!(project: other)
    end

    assert_equal other, @card.reload.project
  end

  test 'an untouched organisation does not revert a concurrent move to no organisation' do
    stale_submit(title: 'B renamed it') do
      @card.update!(project: nil, organisation_id: nil)
    end

    @card.reload
    assert_nil @card.organisation_id
    assert_equal 'B renamed it', @card.title
  end

  test 'an untouched state does not revert a concurrent transition, or forge a transition row' do
    form = baseline_for(@card)
    move_card(@card, 'dev', 'doing')

    # Worse than the title case: a stale state select would move the card back AND append a real
    # transition row to do it, so the audit trail would record a move nobody made.
    assert_no_difference -> { @card.transitions.count } do
      patch card_path(@card),
            params: { card: form.merge(title: 'B renamed it').merge(_baseline: form) }
    end

    assert_equal 'doing', @card.reload.current_state
    assert_equal 'B renamed it', @card.title
  end

  # --- Direction 2: a changed field must still be written ---------------------------------------

  test 'every field is still writable when it actually changed' do
    other_org = organisations(:globex)
    OrganisationMembership.create!(user: users(:one), organisation: other_org)
    other_project = Project.create!(name: 'Globex thing', organisation: other_org)

    changes = {
      title: 'Changed title',
      description: 'Changed body',
      type: 'chore',
      assignee_id: users(:two).id,
      organisation_id: other_org.id,
      project_id: other_project.id,
      **position_params(@card, 'dev', 'doing')
    }

    stale_submit(changes)

    assert_response :redirect
    @card.reload
    assert_equal 'Changed title', @card.title
    assert_equal 'Changed body', @card.description
    assert_predicate @card, :chore?
    assert_equal users(:two), @card.assignee
    assert_equal other_org.id, @card.organisation_id
    assert_equal other_project.id, @card.project_id
    assert_equal 'doing', @card.current_state
  end

  test 'clearing a field to blank is a change, not an untouched field' do
    stale_submit(assignee_id: '', project_id: '', description: '')

    @card.reload
    assert_nil @card.assignee_id
    assert_nil @card.project_id
    # nil rather than "": Card runs strip_attributes, which nils a blank. The filter's job is to
    # let the write through; what the model then does with it is the model's business.
    assert_nil @card.description
  end

  # --- Edge cases --------------------------------------------------------------------------------

  test 'a request with no _baseline behaves exactly as before' do
    # An old cached form, or any non-browser client. This has to keep working or the feature is a
    # breaking change rather than an addition.
    patch card_path(@card), params: { card: { title: 'Plain old overwrite' } }

    assert_response :redirect
    assert_equal 'Plain old overwrite', @card.reload.title
  end

  test 'the duplicate project_id the disabled select emits collapses before filtering' do
    @card.update!(project: nil, organisation_id: nil)
    form = baseline_for(@card.reload)

    # render_project_select emits a hidden blank before the select, so a disabled select submits
    # only the blank. Rack collapses duplicates last-wins before any of this runs.
    patch card_path(@card),
          params: { card: form.merge(title: 'Renamed', project_id: '').merge(_baseline: form) }

    assert_response :redirect
    @card.reload
    assert_equal 'Renamed', @card.title
    assert_nil @card.project_id
  end

  test 'a 422 and retry does not lose the protection' do
    form = baseline_for(@card)

    # First attempt fails validation.
    patch card_path(@card), params: { card: form.merge(title: '').merge(_baseline: form) }
    assert_response :unprocessable_content

    # Someone else edits while the error page is on screen.
    @card.update!(description: 'A rewrote the body')

    # The retry re-submits the form, which still carries the ORIGINAL baseline — the error page
    # re-renders from the rejected object, so the baseline is the one from the first render.
    patch card_path(@card), params: { card: form.merge(title: 'Fixed').merge(_baseline: form) }

    assert_response :redirect
    @card.reload
    assert_equal 'Fixed', @card.title
    assert_equal 'A rewrote the body', @card.description
  end

  test 'the form renders a baseline for every field it shows' do
    get edit_card_path(@card)

    assert_response :success
    Components::Card::Resource::Form::BASELINE_ATTRIBUTES.each do |attribute|
      assert_match(/name="card\[_baseline\]\[#{attribute}\]"/, response.body,
                   "no baseline rendered for #{attribute}")
    end
  end

  test 'the baseline is not rendered for a new card' do
    get new_card_path

    assert_response :success
    assert_no_match(/card\[_baseline\]/, response.body)
  end

  test '_baseline is never assignable to the record' do
    form = baseline_for(@card)

    patch card_path(@card),
          params: { card: form.merge(title: 'Renamed').merge(_baseline: form) }

    assert_response :redirect
    assert_not @card.reload.respond_to?(:_baseline)
  end
end
