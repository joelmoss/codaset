# frozen_string_literal: true

require 'test_helper'

# The interleavings the design review traced against the commands that move cards (ADR 0005, #94),
# each pinned down without threads: by the locks a command takes, in order, or by somebody else's
# write landing the moment one of its locks is granted. The ones that need two real connections
# are LockOrderConcurrencyTest's.
class LockOrderCommandsTest < ActiveSupport::TestCase
  setup do
    @triage = bug_triage
    @delivery = delivery
    @platform = two_workflow_project(triage: @triage, delivery_workflow: @delivery)
    @admin = organisations(:acme).creator
  end

  def card(status, project: @platform)
    Card.create!(title: 'Card', type: :bug, creator: users(:one), project:,
                 organisation: organisations(:acme), state: status.id,
                 starting_workflow_id: status.workflow_id)
  end

  def archive(workflow, replacement)
    Workflows::ArchiveWorkflow.call(workflow:, actor: @admin, replacement_id: replacement.id)
  end

  def ids(*records) = records.map(&:id).sort

  def statuses_of(*workflows) = ids(*workflows.flat_map(&:statuses))

  # Archiving cannot strand a card moved on to the workflow meanwhile, overwrite a move made
  # meanwhile, or deadlock with one: both workflows (so two archives naming each other take turns),
  # every project using it (handed over at the end, so a project change waits), every status of
  # both (so no move or relocation is halfway through any of them), then the cards in id order.
  test 'archiving locks both workflows, its projects, every status of both, then its cards' do
    cards = [card(status_named(@delivery, 'Backlog')), card(status_named(@delivery, 'Shipped'))]

    locks = locks_taken { archive(@delivery, @triage) }

    assert_equal([ids(@delivery, @triage), [@platform.id],
                  statuses_of(@delivery, @triage), ids(*cards)],
                 %w[workflows projects statuses cards].map { |table| firsts(locks, table) })
    assert_equal %w[workflows projects statuses cards], locks.map(&:first).uniq
    assert(locks.select { it.first == 'workflows' }.all? { it.last == 'FOR NO KEY UPDATE' })
  end

  # A card moved between reading the cards to archive and locking it is moved from where it is
  # now — never sent where its old status would have gone, overwriting the move.
  test 'archiving moves a card from where it is when locked, not where it was read' do
    moving = card(status_named(@delivery, 'Backlog'))
    building = status_named(@delivery, 'Building')

    result = interleaving(Card, -> { Card.find(moving.id).transition_to!(building.id) }) do
      archive(@delivery, @triage)
    end

    assert_predicate result, :ok?
    assert_equal status_named(@triage, 'Fixing'), moving.reload.status
  end

  # Removing a workflow from a project keeps the same order as archiving one, so the two cannot
  # deadlock: the workflows shared, the project FOR NO KEY UPDATE (which an archive's
  # project_workflows insert can still reference), every status of both, then the cards.
  test 'removing a workflow from a project keeps the one lock order' do
    cards = [card(status_named(@delivery, 'Backlog')), card(status_named(@delivery, 'Shipped'))]

    locks = locks_taken do
      Projects::RemoveWorkflow.call(project: @platform, actor: @admin, workflow_id: @delivery.id,
                                    replacement_id: @triage.id)
    end

    assert_equal %w[workflows projects statuses cards], locks.map(&:first).uniq
    assert_equal([['workflows', 'FOR SHARE']] * 2, locks.first(2).map { [it.first, it.last] })
    assert_equal ['projects', @platform.id, 'FOR NO KEY UPDATE'], locks[2]
    assert_equal statuses_of(@delivery, @triage), firsts(locks, 'statuses')
    assert_equal ids(*cards), firsts(locks, 'cards')
  end

  # A card relocated, the moment before its lock was granted, to another project using the same
  # workflow is still on one of the statuses being drained — but it is no longer one of this
  # project's cards, so it stays where its new project has it.
  test 'removing a workflow leaves a card relocated meanwhile to another project alone' do
    other = two_workflow_project('Mag', triage: @triage, delivery_workflow: @delivery)
    backlog = status_named(@delivery, 'Backlog')
    relocated = card(backlog)
    relocate = -> { Card::Relocate.call(card: Card.find(relocated.id), actor: @admin, project: other) }

    result = interleaving(Card, relocate) do
      Projects::RemoveWorkflow.call(project: @platform, actor: @admin, workflow_id: @delivery.id,
                                    replacement_id: @triage.id)
    end

    assert_predicate result, :ok?
    assert_equal [other, backlog], [relocated.reload.project, relocated.status]
  end

  # Adding a workflow shares it before the project, so an archive of it either finishes first —
  # and the add is refused — or waits until the project uses it, and hands the project over.
  test 'adding a workflow to a project shares it before locking the project' do
    project = Project.create!(name: 'Mag', organisation: organisations(:acme))

    locks = locks_taken do
      Projects::AddWorkflow.call(project:, actor: @admin, workflow_id: @delivery.id)
    end

    assert_equal [['workflows', @delivery.id, 'FOR SHARE'],
                  ['projects', project.id, 'FOR NO KEY UPDATE']], locks.first(2)
  end

  # Two archives naming each other as replacement: each locks both, so the second waits for the
  # first and finds its replacement archived.
  test 'an archive whose replacement was archived the moment its locks were granted is refused' do
    result = interleaving(Workflow, -> { archive(@triage, @delivery) }) do
      archive(@delivery, @triage)
    end

    assert_equal :workflow_missing, result.reason
    # The simulated archive shares this test's transaction, so the refusal rolls it back too.
    assert_nil @delivery.reload.archived_at
  end

  # Accepting a linked copy's update archives the statuses its source deleted after moving their
  # cards; every status of the copy is locked before any card is read, so a card moving into one
  # meanwhile either lands first and is moved out with the rest, or waits and finds it archived.
  test 'accepting an update locks every status of the copy before any of its cards' do
    copy = linked_copy_with_doing
    card_on_doing = card(copy.statuses.find_by!(name: 'Doing'), project: nil)
    source = copy.source
    Workflows::DeleteStatus.call(workflow: source, actor: users(:one),
                                 status_id: status_named(source, 'Doing').id, destination_id: nil)

    locks = locks_taken do
      Workflows::AcceptUpdate.call(workflow: copy, actor: users(:one),
                                   version: source.reload.version)
    end

    copy_statuses = statuses_of(copy)
    before_cards = locks.take_while { it.first != 'cards' }
    assert_equal copy_statuses, (firsts(before_cards, 'statuses') & copy_statuses)
    assert_equal 'To do', card_on_doing.reload.status.name
  end

  # Every card on every status the update removes is walked once, in id order — never status by
  # status, which would go back down the ids for the second status's cards.
  test 'an update removing two statuses moves all their cards in one walk, in id order' do
    copy = linked_copy_with_doing(also: 'Review')
    low, high = copy.statuses.where(name: %w[Doing Review]).sort_by(&:id)
    older = card(high, project: nil)
    newer = card(low, project: nil)
    source = copy.source
    [low, high].each do |status|
      Workflows::DeleteStatus.call(workflow: source, actor: users(:one), destination_id: nil,
                                   status_id: status_named(source, status.name).id)
    end

    result = Workflows::AcceptUpdate.call(workflow: copy, actor: users(:one),
                                          version: source.reload.version)

    assert_predicate result, :ok?
    assert_equal(['To do', 'To do'], [older, newer].map { it.reload.status.name })
  end

  # Syncing a template does the same for the statuses its definition dropped.
  test 'syncing a template locks every status of it before any card' do
    definition = Workflow::Template.fetch(:team_kanban)
    template = definition.workflow
    trimmed = definition.with(statuses: definition.statuses.reject { it[:name] == 'Review' })

    locks = locks_taken { Workflow::Template.sync!([trimmed]) }

    before_cards = locks.take_while { it.first != 'cards' }
    assert_equal statuses_of(template), firsts(before_cards, 'statuses') & statuses_of(template)
  end

  private

    # The distinct ids locked in a table, in the order first locked.
    def firsts(locks, table) = locks.select { it.first == table }.map(&:second).uniq

    # Joel's personal to-do workflow with a Doing status (and `also`), linked into Acme and
    # brought level.
    def linked_copy_with_doing(also: nil)
      personal = workflows(:personal_one_todo)
      Workflows::SetSharing.call(workflow: personal, actor: users(:one), sharing: 'organisations')
      copy = Workflows::LinkCopy.call(workflow: personal, organisation: organisations(:acme),
                                      actor: users(:one)).value
      ['Doing', also].compact.each do |name|
        Workflows::AddStatus.call(workflow: personal, actor: users(:one), name:,
                                  category: 'in_progress', stage_id: nil)
      end
      Workflows::AcceptUpdate.call(workflow: copy, actor: users(:one),
                                   version: personal.reload.version)
      copy.reload
    end
end
