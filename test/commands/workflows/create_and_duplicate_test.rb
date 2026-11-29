# frozen_string_literal: true

require 'test_helper'

# A new, blank workflow, and an independent copy of one you can see — both owned by an
# organisation whose workflows the actor manages, and both recorded in the new workflow's history.
# User one is in their personal organisation and Acme; user two is in Acme and Globex.
class Workflows::CreateAndDuplicateTest < ActiveSupport::TestCase
  setup do
    @joel = users(:one)
    @acme = organisations(:acme)
  end

  test 'a new workflow has one status per category, the Done one final, and a success outcome' do
    result = Workflows::CreateWorkflow.call(organisation: @acme, actor: @joel)
    workflow = result.value

    assert_predicate result, :ok?
    assert_equal @acme, workflow.organisation
    assert_equal I18n.t('workflows.new_name'), workflow.name
    assert_equal([%w[Triage triage false], ['Not started', 'not_started', 'false'],
                  ['In progress', 'in_progress', 'false'], %w[Waiting waiting false],
                  %w[Done done true]],
                 workflow.statuses.in_board_order.map { [it.name, it.category, it.final.to_s] })
    assert_equal([[I18n.t('workflows.blank_outcome'), true]],
                 workflow.outcomes.map { [it.name, it.success] })
    assert_predicate workflow, :free?
    assert_predicate workflow, :sharing_private?
    assert_equal [I18n.t('workflow_events.create_workflow')], workflow.events.map(&:description)
    assert_equal @joel, workflow.events.first.actor
  end

  test 'only someone who manages the organisation’s workflows makes one' do
    result = Workflows::CreateWorkflow.call(organisation: @acme, actor: users(:two))

    assert_equal :not_workflow_manager, result.reason
  end

  # The source is share-locked before any of its parts are read, and held until they are copied, so
  # an update landing on it meanwhile cannot leave the copy with half of one definition and half
  # of another — a status copied without the role it requires, say.
  test 'duplicating and linking share-lock the source before reading any of its parts' do
    editorial = workflows(:acme_editorial)
    globex = organisations(:globex)
    editorial.update!(sharing: :organisations)
    [-> { Workflows::DuplicateWorkflow.call(workflow: editorial, actor: @joel) },
     -> { Workflows::LinkCopy.call(workflow: editorial, organisation: globex, actor: users(:two)) }]
      .each do |copy|
        queries = []
        callback = lambda do |*, payload|
          table = payload[:sql][/FROM "(\w+)"/, 1]
          queries << [table, payload[:sql].end_with?(' FOR SHARE')] if table
        end
        ActiveSupport::Notifications.subscribed(callback, 'sql.active_record') do
          assert_predicate copy.call, :ok?
        end

        shared = queries.index(['workflows', true])
        part_tables = %w[stages outcomes roles statuses allowed_moves]
        parts = queries.index { part_tables.include?(it.first) }
        assert shared, 'the source workflow was never share-locked'
        assert_operator shared, :<, parts
      end
  end

  test 'duplicating copies the definition, independently, but not role holders or history' do
    editorial = workflows(:acme_editorial)

    copy = Workflows::DuplicateWorkflow.call(workflow: editorial, actor: @joel).value

    assert_equal @acme, copy.organisation
    assert_equal I18n.t('workflows.duplicate_name', name: editorial.name), copy.name
    assert_not copy.linked?
    assert_nil copy.source
    assert_predicate copy, :sharing_private?
    assert_predicate copy, :restricted?
    assert_equal(editorial.statuses.active.in_board_order.map { [it.name, it.stage&.name] },
                 copy.statuses.in_board_order.map { [it.name, it.stage&.name] })
    assert_equal editorial.stages.map(&:name), copy.stages.map(&:name)
    assert_equal editorial.outcomes.active.in_order.map(&:name),
                 copy.outcomes.in_order.map(&:name)
    assert_equal editorial.allowed_moves.count, copy.allowed_moves.count
    assert_equal ['Legal'], copy.statuses.find_by!(name: 'Scheduled').roles.map(&:name)
    assert_empty RoleHolder.where(role: copy.roles)
    assert(copy.statuses.all? { it.source_id.nil? })
    assert_equal [I18n.t('workflow_events.duplicate_workflow', source: editorial.name)],
                 copy.events.map(&:description)
  end

  test 'a duplicate is editable, and editing it leaves the original alone' do
    editorial = workflows(:acme_editorial)
    copy = Workflows::DuplicateWorkflow.call(workflow: editorial, actor: @joel).value

    result = Workflows::RenameStatus.call(workflow: copy, actor: @joel, name: 'Writing',
                                          status_id: copy.statuses.find_by!(name: 'Drafting').id)

    assert_predicate result, :ok?
    assert editorial.statuses.exists?(name: 'Drafting')
  end

  test 'a linked copy duplicates into an ordinary workflow, keeping its own colours' do
    personal = workflows(:personal_one_todo)
    Workflows::SetSharing.call(workflow: personal, actor: @joel, sharing: 'organisations')
    linked = Workflows::LinkCopy.call(workflow: personal, organisation: @acme, actor: @joel).value
    todo = linked.statuses.find_by!(name: 'To do')
    Workflows::RecolourStatus.call(workflow: linked, actor: @joel, status_id: todo.id,
                                   colour: 'pink')

    copy = Workflows::DuplicateWorkflow.call(workflow: linked, actor: @joel).value

    assert_not copy.linked?
    assert_equal 'pink', copy.statuses.find_by!(name: 'To do').colour
    assert_not copy.statuses.find_by!(name: 'To do').own_colour?
  end

  test 'only someone who manages the organisation’s workflows duplicates one' do
    result = Workflows::DuplicateWorkflow.call(workflow: workflows(:personal_one_todo),
                                               actor: users(:two))

    assert_equal :not_workflow_manager, result.reason
  end
end
