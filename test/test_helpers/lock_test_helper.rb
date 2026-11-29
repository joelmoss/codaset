# frozen_string_literal: true

# Seeing which row locks a block takes, and simulating somebody else's write landing at a chosen
# moment — the tools the lock-order tests (ADR 0005) are written with.
module LockTestHelper
  # The rows locked, as `[table, id, clause]`, in the order the block took them.
  def locks_taken(&)
    locks = []
    callback = lambda do |*, payload|
      sql = payload[:sql]
      next if !sql.match?(/ FOR (NO KEY UPDATE|UPDATE|SHARE)\z/)

      binds = payload[:type_casted_binds]
      binds = binds.call if binds.respond_to?(:call)
      locks << [sql[/FROM "(\w+)"/, 1], binds&.first, sql[/FOR (NO KEY UPDATE|UPDATE|SHARE)\z/]]
    end
    ActiveSupport::Notifications.subscribed(callback, 'sql.active_record', &)
    locks
  end

  # Runs the block with `write` firing once, just after the first `model` row it locks — as if
  # another connection's write had committed the moment before this one's lock was granted. The
  # write runs with its own lock ledger, as another connection's would.
  def interleaving(model, write)
    fired = false
    hook = Module.new do
      define_method(:lock!) do |*args, **kwargs|
        super(*args, **kwargs).tap do
          next if fired

          fired = true
          LockOrder.separately(&write)
        end
      end
    end
    model.prepend(hook)
    yield
  ensure
    hook.module_eval { remove_method :lock! }
  end

  # Runs the block with `write` firing once, just before the first `model` row it inserts — after
  # the record validated, before any lock its callbacks take — as if another connection's write
  # had committed in that moment, when the new row was invisible to it.
  def before_insert(model, write)
    fired = false
    hook = Module.new do
      define_method(:_create_record) do |*args, **kwargs, &block|
        if !fired
          fired = true
          LockOrder.separately(&write)
        end
        super(*args, **kwargs, &block)
      end
    end
    model.prepend(hook)
    yield
  ensure
    hook.module_eval { remove_method :_create_record }
  end
end
