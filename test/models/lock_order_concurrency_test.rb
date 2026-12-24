# frozen_string_literal: true

require 'test_helper'
require 'test_helpers/project_cleanup_helper'

# The interleavings from the #94 design review that only two real connections show (ADR 0005):
# this test's connection holds what one command holds at the moment that matters, a worker runs
# the other, and the worker must wait for it — on the first lock of the one order they share —
# rather than strand a card, overwrite a write or deadlock. LockOrderCommandsTest pins down the
# rest without threads.
class LockOrderConcurrencyTest < ActiveSupport::TestCase
  include ProjectCleanupHelper

  # Independent connections must see the setup rows and contend on real PostgreSQL row locks.
  self.use_transactional_tests = false

  setup do
    @triage = bug_triage
    @delivery = delivery
    @platform = two_workflow_project("Concurrent #{SecureRandom.hex(6)}",
                                     triage: @triage, delivery_workflow: @delivery)
    @admin = organisations(:acme).creator
    @cards = []
  end

  teardown do
    @worker&.kill if @worker&.alive?
    @worker&.join
  ensure
    Card.where(id: @cards).find_each(&:destroy!)
    destroy_with_numbers!(@platform) if @platform
    [@triage, @delivery].compact.each { Workflow.find_by(id: it.id)&.destroy! }
  end

  # A relocation on to a workflow holds it shared; an archive waits for it, then moves the card
  # off with the rest — never leaving it on the archived workflow.
  test 'a card relocated on to a workflow being archived is moved off by the archive' do
    moving = card(status_named(@triage, 'Fixing'))

    ApplicationRecord.transaction do
      relocated = Card::Relocate.call(card: moving, actor: users(:one), project: @platform,
                                      status: status_named(@delivery, 'Building'))
      assert_predicate relocated, :ok?

      start_worker { archive(@delivery, @triage) }
      wait_for_worker_to_block
    end

    assert_predicate worker_result, :ok?
    assert_equal status_named(@triage, 'Fixing'), moving.reload.status
  end

  # A drop renumbers the other cards in its column in board order, which can meet a family locked in
  # id order going the other way. Each command that locks several cards takes their columns first,
  # so it waits there, holding no card the drop still wants.
  {
    'reordering children' => lambda do |parent, first, second|
      Card::ReorderChild.call(card: parent, actor: parent.creator, child_id: first.id,
                              after: second.id)
    end,
    'changing a parent' => lambda do |parent, first, _|
      Card::SetParent.call(card: first, actor: parent.creator, parent: nil)
    end,
    'deleting a parent' => lambda do |parent, *|
      Card::Destroy.call(card: parent, actor: parent.creator,
                         title_digest: Card::Destroy.title_digest(parent),
                         children_digest: Card::Destroy.children_digest(parent))
    end,
    'creating a child' => lambda do |parent, *|
      child = Card.new(title: 'New', type: :bug, project: parent.project)
      Card::CreateChild.call(card: parent, actor: parent.creator, child:)
    end
  }.each do |name, command|
    test "#{name} waits for a drop that is renumbering the same cards" do
      column = status_named(@triage, 'Fixing')
      parent, first, second = family = Array.new(3) { card(column) }
      [first, second].each do |child|
        assert_predicate Card::SetParent.call(card: child, actor: users(:one), parent:), :ok?
      end

      ApplicationRecord.transaction do
        # Card::Move's column, then its renumbering, the later cards first.
        LockOrder.lock!(statuses: [column])
        second.update!(board_position: 8)
        start_worker { command.call(*family.map { Card.find(it.id) }) }
        wait_for_worker_to_block
        [first, parent].each { it.update!(board_position: 9) }
      end

      assert_predicate worker_result, :ok?
      @cards.concat(Card.where(parent_id: parent.id).ids - @cards)
    end
  end

  # The traced deadlock: an archive holding a card a move renumbers, wanting the card the move
  # holds. Locking every status before any card, the archive waits on the move's columns before it
  # takes a card — even with the workflow lock left out of the picture.
  test 'an archive waits for a move that renumbers one of its cards, rather than deadlocking' do
    renumbered = card(status_named(@delivery, 'Backlog'))
    moving = card(status_named(@delivery, 'Building'))

    ApplicationRecord.transaction do
      # Card::Move's columns and its card, as it holds them before it renumbers the column.
      LockOrder.lock!(statuses: [status_named(@delivery, 'Building'),
                                 status_named(@delivery, 'Backlog')],
                      cards: [moving])
      start_worker { archive(@delivery, @triage) }
      wait_for_worker_to_block

      renumbered.update_columns(board_position: 7) # rubocop:disable Rails/SkipsModelValidations
    end

    assert_predicate worker_result, :ok?
    assert_equal @triage, renumbered.reload.workflow
    assert_equal @triage, moving.reload.workflow
  end

  # Two archives naming each other as replacement: each locks both workflows, so the second waits
  # and finds its replacement archived, rather than both going through and leaving neither live.
  test 'archiving two workflows into each other at once lets only the first through' do
    ApplicationRecord.transaction do
      assert_predicate archive(@delivery, @triage), :ok?

      start_worker { archive(@triage, @delivery) }
      wait_for_worker_to_block
    end

    assert_equal :workflow_missing, worker_result.reason
    assert_nil @triage.reload.archived_at
    assert_predicate @delivery.reload.archived_at, :present?
  end

  # The traced deadlock: a delete detaching the project's cards, then waiting on the project a
  # removal holds, while the removal waits on those cards. Locking the project before touching its
  # cards, the delete waits for the removal to finish, then detaches the cards where it left them.
  test 'deleting a project waits for a workflow removal from it, rather than deadlocking' do
    moving = card(status_named(@delivery, 'Building'))

    ApplicationRecord.transaction do
      # Projects::RemoveWorkflow's locks, as it holds them before it moves the project's cards.
      LockOrder.lock!(shared: [@triage, @delivery], projects: [@platform])
      start_worker { Projects::Destroy.call(project: Project.find(@platform.id), actor: @admin) }
      wait_for_worker_to_block

      result = Projects::RemoveWorkflow.call(project: @platform, actor: @admin,
                                             workflow_id: @delivery.id,
                                             replacement_id: @triage.id)
      assert_predicate result, :ok?
    end

    assert_predicate worker_result, :ok?
    assert_not Project.exists?(@platform.id)
    @platform = nil
    assert_equal [nil, status_named(@triage, 'Fixing')], [moving.reload.project, moving.status]
  end

  private

    def card(status)
      Card.create!(title: 'Card', type: :bug, creator: users(:one), project: @platform,
                   organisation: organisations(:acme), state: status.id,
                   starting_workflow_id: status.workflow_id).tap { @cards << it.id }
    end

    def archive(workflow, replacement)
      Workflows::ArchiveWorkflow.call(workflow:, actor: @admin, replacement_id: replacement.id)
    end

    def start_worker
      pid = Queue.new
      @worker = Thread.new do
        ActiveRecord::Base.connection_pool.with_connection do |connection|
          connection.execute("SET lock_timeout = '5s'")
          pid << connection.select_value('SELECT pg_backend_pid()').to_i
          yield
        ensure
          connection.execute('RESET lock_timeout')
        end
      end
      @worker.report_on_exception = false
      @worker_pid = pid.pop
    end

    # Until the worker waits on a lock this connection holds — polled, because there is no event
    # to wait on; it never decides the outcome, only how soon the test goes on.
    def wait_for_worker_to_block
      connection = ActiveRecord::Base.connection
      deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + 5
      loop do
        blocked = connection.uncached do
          connection.select_value(<<~SQL.squish)
            SELECT pg_backend_pid() = ANY(pg_blocking_pids(#{@worker_pid}))
          SQL
        end
        return if blocked

        @worker.value if !@worker.alive?

        raise 'Worker did not wait for the held row lock' if
          Process.clock_gettime(Process::CLOCK_MONOTONIC) >= deadline

        sleep 0.01
      end
    end

    def worker_result
      raise 'Worker did not finish' if !@worker.join(10)

      @worker.value
    end
end
