# frozen_string_literal: true

require 'test_helper'
require 'test_helpers/project_cleanup_helper'

class CardBoardConcurrencyTest < ActiveSupport::TestCase
  include ProjectCleanupHelper

  # Independent connections must see the setup rows and contend on real PostgreSQL row locks.
  self.use_transactional_tests = false

  setup do
    @project = Project.create!(name: "Concurrent board #{SecureRandom.hex(6)}",
                               organisation: organisations(:acme))
    @todo = statuses(:acme_plan_todo)
    @doing = statuses(:acme_plan_doing)
    @card = Card.create!(title: 'Concurrent card', type: :feature, creator: users(:one),
                         organisation: @project.organisation, project: @project,
                         state: @todo.id)
  end

  teardown do
    @worker&.kill if @worker&.alive?
    @worker&.join
  ensure
    @card&.destroy!
    destroy_with_numbers!(@project) if @project
  end

  test 'only one agent can claim an unassigned card even for the same operator' do
    actor = users(:one)
    claim = lambda do
      Card::Assign.call(card: Card.find(@card.id), actor:, assignee: actor,
                        original_assignee_id: nil)
    end
    @card.with_lock do
      start_worker(&claim)
      wait_for_worker_to_block
      assert_predicate claim.call, :ok?
    end

    assert_equal :conflict, worker_result.reason
    assert_equal actor, @card.reload.assignee
  end

  test 'a reorder waiting for a card lets its ordinary transition finish' do
    @card.with_lock do
      start_worker do
        Card::Move.call(card: Card.find(@card.id), to: @doing, actor: users(:one)).ok?
      end

      # The reorder now holds the destination status and waits for our card. An ordinary
      # transition must still be able to finish before we commit.
      wait_for_worker_to_block
      @card.update!(state: @doing.id)
    end

    assert worker_result
    assert_equal @doing, @card.reload.status
    assert_equal 1, @card.board_position
  end

  private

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
