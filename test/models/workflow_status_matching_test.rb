# frozen_string_literal: true

require 'test_helper'

# Where a card lands when it changes workflow without anyone picking a status: the prototype's
# mapStatus. Same category first, else the nearest one; a Done card lands in the last Done.
class WorkflowStatusMatchingTest < ActiveSupport::TestCase
  setup do
    @triage = bug_triage
    @delivery = delivery
  end

  test 'a status maps to the first status of its category' do
    assert_equal 'Building', @delivery.status_matching(status_named(@triage, 'Fixing')).name
    assert_equal 'Backlog', @delivery.status_matching(status_named(@triage, 'Confirmed')).name
  end

  test 'a category the workflow lacks falls back to the nearest one' do
    assert_equal 'Backlog', @delivery.status_matching(status_named(@triage, 'New')).name
    assert_equal 'Building',
                 @delivery.status_matching(status_named(@triage, 'Waiting on reporter')).name
  end

  test 'a Done status maps to the last Done' do
    staged = workflows(:acme_delivery)

    assert_equal statuses(:acme_build_done), staged.status_matching(status_named(@triage, 'Fixed'))
  end

  test 'no status at all maps to the entry status' do
    assert_equal 'Backlog', @delivery.status_matching(nil).name
  end
end
