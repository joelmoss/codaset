# frozen_string_literal: true

require 'test_helper'

class CardBoardConcurrencyTest < ActiveSupport::TestCase
  # Independent connections must see the setup rows and contend on real PostgreSQL row locks.
  self.use_transactional_tests = false

  setup do
    @project = Project.create!(name: "Concurrent board #{SecureRandom.hex(6)}",
                               organisation: organisations(:acme))
    @pipeline = @project.pipelines.in_order.first
    @card = Card.create!(title: 'Concurrent card', type: :feature, creator: users(:one),
                         organisation: @project.organisation, project: @project)
    @card.update!(pipeline_id: @pipeline.id, state: 'todo')
  end

  teardown do
    @worker&.kill if @worker&.alive?
    @worker&.join
  ensure
    @card&.destroy!
    @project&.destroy!
  end

  test 'a reorder waiting for a card lets its ordinary transition finish' do
    @card.with_lock do
      start_worker do
        Card.find(@card.id).move_on_board(state: 'doing', before_id: nil)
      end

      # The reorder now holds the pipeline and waits for our card. An ordinary transition must
      # still be able to acquire the pipeline foreign key's KEY SHARE lock before we commit.
      wait_for_worker_to_block
      @card.update!(state: 'doing')
    end

    assert worker_result
    assert_equal 'doing', @card.reload.current_state
    assert_equal 1, @card.board_position
  end

  test 'draining waits for the pipeline before locking any of its cards' do
    @pipeline.with_lock('FOR NO KEY UPDATE') do
      start_worker { Pipeline.find(@pipeline.id).drain_and_archive! }
      wait_for_worker_to_block

      # A drain that locks cards first reaches the pipeline update holding this card already.
      # NOWAIT makes that inverse order fail deterministically instead of hanging the test.
      @card.lock!('FOR UPDATE NOWAIT')
    end

    worker_result
    assert_predicate @pipeline.reload, :archived?
    assert_equal 'triage', @card.reload.current_state
    assert_nil @card.pipeline_id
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
