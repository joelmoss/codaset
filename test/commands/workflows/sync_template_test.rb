# frozen_string_literal: true

require 'test_helper'
require 'rake'

# Bringing Codaset's template workflows level with their definitions in Workflow::Template, as a
# new version each linked copy is offered (ADR 0004). Run on every deploy, so it must do nothing
# when they already match.
class Workflows::SyncTemplateTest < ActiveSupport::TestCase
  setup do
    @definition = Workflow::Template.fetch(:team_kanban)
    @template = @definition.workflow
    @copy = Workflows::LinkCopy.call(workflow: @template, organisation: organisations(:acme),
                                     actor: nil).value
  end

  def changed_definition
    statuses = @definition.statuses.map { it[:name] == 'Ready' ? it.merge(limit: 5) : it }
    @definition.with(statuses: [*statuses, { name: 'Blocked', category: :waiting }],
                     outcomes: [*@definition.outcomes, ['Split', false]])
  end

  test 'a changed definition is a new version of the template, offered to its linked copies' do
    ready = @template.statuses.find_by!(name: 'Ready')

    assert_equal({ team_kanban: :updated }, Workflow::Template.sync!([changed_definition]))

    assert_equal 5, ready.reload.card_limit
    assert_predicate @copy.reload, :update_offered?
    assert_equal [I18n.t('workflow_events.sync_template', template: @definition.name)],
                 Workflow::Update.new(@copy).changes.map(&:description)

    Workflows::AcceptUpdate.call(workflow: @copy, actor: nil, version: @template.reload.version)
    assert_equal 5, @copy.statuses.find_by!(source_id: ready.id).card_limit
    assert_includes @copy.statuses.active.map(&:name), 'Blocked'
    assert_includes @copy.outcomes.active.map(&:name), 'Split'
  end

  test 'a status the definition no longer has is archived, and its copy follows' do
    review = @template.statuses.find_by!(name: 'Review')
    trimmed = @definition.with(statuses: @definition.statuses.reject { it[:name] == 'Review' })

    Workflow::Template.sync!([trimmed])

    assert_predicate review.reload, :archived?
    Workflows::AcceptUpdate.call(workflow: @copy, actor: nil, version: @template.reload.version)
    assert_not_includes @copy.statuses.active.map(&:name), 'Review'
  end

  test 'a definition the template already matches changes nothing, however often it runs' do
    Workflow::Template.sync!([changed_definition])
    version = @template.reload.version
    events = @template.events.count

    assert_equal({ team_kanban: :unchanged }, Workflow::Template.sync!([changed_definition]))
    assert_equal version, @template.reload.version
    assert_equal events, @template.events.count

    Workflow::Template.sync!
    assert_equal Workflow::Template.keys.index_with(:unchanged), Workflow::Template.sync!
  end

  # Two deploys' hooks can run at once. The command compares the definition only once it holds the
  # workflow's lock, so the one that waited sees the other's sync and records nothing.
  test 'a sync that lands while another waits for the lock is not applied twice' do
    other = -> { Workflow::Template.sync!([changed_definition]) }

    result = interleaving(Workflow, other) do
      Workflows::SyncTemplate.call(workflow: @template, actor: nil, template: changed_definition)
    end

    # Only the refusal can be asserted: the simulated sync shares this test's connection, so the
    # refusal rolls it back too, where another server's would have committed.
    assert_equal :unchanged, result.reason
  end

  test 'stages, roles and allowed moves sync too, once' do
    editorial = Workflow::Template.fetch(:editorial)
    statuses = editorial.statuses.map do |status|
      status[:name] == 'Editing' ? status.merge(stage: 'Write', roles: ['Editor']) : status
    end
    moved = ->(ref) { ref == 'Edit/Editing' ? 'Write/Editing' : ref }
    edges = editorial.edges.to_h { |from, tos| [moved.call(from), tos.map(&moved)] }
    edges['Pitches'] += ['Write/Editing']
    changed = editorial.with(stages: %w[Write Edit Publish Archive], statuses:, edges:)
    editorial.workflow

    assert_equal({ editorial: :updated }, Workflow::Template.sync!([changed]))
    assert_equal({ editorial: :unchanged }, Workflow::Template.sync!([changed]))
    workflow = editorial.workflow
    assert_equal %w[Write Edit Publish Archive], workflow.stages.map(&:name)
    assert_equal %w[Editor Legal], workflow.roles.active.in_order.map(&:name)
    assert_equal 'Write', workflow.statuses.active.find_by!(name: 'Editing').stage.name

    assert_equal({ editorial: :updated }, Workflow::Template.sync!([editorial]))
    assert_equal %w[Legal], workflow.roles.active.map(&:name)
  end

  test 'a template not built yet is created' do
    assert_equal({ hiring: :created },
                 Workflow::Template.sync!([Workflow::Template.fetch(:hiring)]))
    assert Workflow.exists?(template_key: :hiring)
  end

  test 'workflows:sync_templates runs the sync' do
    Rails.application.load_tasks if !Rake::Task.task_defined?('workflows:sync_templates')
    Rake::Task['workflows:sync_templates'].reenable

    assert_output(/team_kanban: unchanged/) { Rake::Task['workflows:sync_templates'].invoke }
  end
end
