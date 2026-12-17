# frozen_string_literal: true

module Dogfood
  # A separate PostgreSQL session lock from Reset::LOCK: preflight admits normal traffic.
  # Drain admitted work before touching any tables. Hold through after_commit, without
  # putting a transaction around each request. A dead operator loses both locks.
  module Maintenance
    LOCK = 0x43_53_47_41_54_45

    class Busy < StandardError; end

    # While the exclusive request waits, PostgreSQL refuses every new shared try-lock, so all
    # private traffic gets 503. A hung request must not keep it there: give up at the deadline.
    def self.replace(connection, timeout: nil)
      locked = acquire(connection, timeout)
      raise Busy, "Active work did not finish within #{format('%g', timeout)}s" if !locked

      yield
    ensure
      connection.execute("SELECT pg_advisory_unlock(#{LOCK})") if locked
    end

    # Answers whether the lock was taken. lock_timeout covers advisory waits too.
    def self.acquire(connection, timeout)
      previous = connection.select_value('SHOW lock_timeout')
      # Zero would mean no timeout at all.
      connection.execute("SET lock_timeout = #{[(timeout * 1000).ceil, 1].max}") if timeout
      connection.execute("SELECT pg_advisory_lock(#{LOCK})")
      true
    rescue ActiveRecord::LockWaitTimeout
      false
    ensure
      connection.execute("SET lock_timeout = #{connection.quote(previous)}") if timeout
    end
    private_class_method :acquire

    # Never queue a request behind replacement and then run it against a different dataset.
    # exec_query bypasses the query cache even when called twice in the same executor.
    def self.with_access(wait: false)
      ApplicationRecord.with_connection do |connection|
        sql = if wait
                "SELECT true FROM pg_advisory_lock_shared(#{LOCK})"
              else
                "SELECT pg_try_advisory_lock_shared(#{LOCK})"
              end
        admitted = connection.exec_query(sql).rows.first.first
        yield admitted
      ensure
        connection.execute("SELECT pg_advisory_unlock_shared(#{LOCK})") if admitted
      end
    end
  end
end
