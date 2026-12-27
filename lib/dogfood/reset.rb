# frozen_string_literal: true

module Dogfood
  class Reset
    class Failed < StandardError; end

    # A session lock spans both the temporary rehearsal and the replacement transaction.
    LOCK = 0x43_53_52_45_53_45_54
    DRAIN_SECONDS = '30'

    # Never cascade into tables outside this list. In particular, api_credentials contains
    # revocations that must survive even when every user ID is replaced.
    DISPOSABLE = %w[
      allowed_moves api_mutations card_dependencies card_events card_numbers card_relations
      card_sources cards comments datasets letter_thief_email_messages one_time_passcodes
      organisation_memberships organisations outcomes project_admins project_codes
      project_workflows projects role_holders roles sessions solid_cache_entries stages
      status_roles statuses transitions users workflow_events workflows
    ].freeze

    def initialize(output: $stdout)
      @output = output
    end

    def run
      @started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
      @stage = 'Checking the current dataset'
      @outcome = 'current dataset retained'
      @disconnects_failed = 0
      check_replaceable!
      if ENV['DOGFOOD_RESET_ENABLED'] != 'true'
        raise Failed, 'Reset disabled; current dataset retained. ' \
                      'Set DOGFOOD_RESET_ENABLED=true and rerun.'
      end

      # Private traffic gets 503 while the drain waits, so a stuck request ends it.
      @drain = Float(ENV.fetch('DOGFOOD_RESET_DRAIN_SECONDS', DRAIN_SECONDS), exception: false)
      if !@drain&.positive?
        raise Failed, 'DOGFOOD_RESET_DRAIN_SECONDS must be a positive number of seconds; ' \
                      'no changes made by this run.'
      end

      @stage = 'Checking database environment'
      ApplicationRecord.with_connection do |connection|
        # A local process can still point at a production database through DATABASE_URL.
        metadata = connection.pool.internal_metadata
        if !metadata.table_exists? || metadata[:environment] != Rails.env
          raise Failed, 'Database environment does not match Rails; current dataset retained.'
        end

        @stage = 'Acquiring reset lock'
        ApplicationRecord.uncached { run_locked(connection) }
      end
    rescue Failed
      raise
    rescue StandardError
      # Database exceptions can include private records. A post-commit failure must never
      # tell the operator that the previous dataset is still available.
      stage = @stage || @snapshot.stage
      raise Failed, "#{stage} failed (elapsed #{elapsed}s); #{@outcome}. #{advice}", cause: nil
    end

    private

      # Production's dataset can be replaced once, by naming it: the setting then says nothing about
      # the one that follows, which is marked permanent besides. Access must be off, since a change
      # made after the copy was saved would be in neither the copy nor the import.
      def check_replaceable!
        return if Dataset.disposable?

        dataset = Dataset.current
        if dataset.nil? || dataset.permanent?
          raise Failed, 'Production data is permanent; current dataset retained.'
        end

        if ENV['DOGFOOD_REPLACE_DATASET'] == dataset.id
          return if !PrivateAccess.current&.enabled?

          raise Failed, 'Set PRIVATE_ACCESS=0 and restart web first, so that nothing changes ' \
                        'meanwhile; current dataset retained.'
        end

        raise Failed, 'Reset is limited to development and test; current dataset retained. ' \
                      'For the one replacement of production, follow docs/dogfooding.md.'
      end

      # A committed replacement can't be undone by another reset: it would discard local work on
      # the new dataset and retire its IDs again.
      def advice
        return "Don't rerun the reset; follow Recovery in docs/dogfooding.md." if @committed

        'Check database access, constraints and mappings before you rerun.'
      end

      def elapsed = (Process.clock_gettime(Process::CLOCK_MONOTONIC) - @started).round(2)

      def run_locked(connection)
        lock = "SELECT pg_backend_pid() WHERE pg_try_advisory_lock(#{LOCK})"
        @owner = connection.select_value(lock)
        if !@owner
          raise Failed, 'Reset already running; no changes made by this run. Wait and rerun.'
        end

        @snapshot = preflight
        progress 'Waiting for active work to finish'
        dataset = begin
          Maintenance.replace(connection, timeout: @drain) { replace(connection) }
        rescue Maintenance::Busy => e
          raise Failed, "#{e.message} (elapsed #{elapsed}s); current dataset retained. Find the " \
                        'stuck request or job, or raise DOGFOOD_RESET_DRAIN_SECONDS, and rerun.'
        end
        @stage = 'Finishing reset'
        finish_failed if @clear_failed || @disconnects_failed.positive?
        @output.puts "Committed dataset #{dataset.id} (elapsed #{elapsed}s). Sign in again."
      ensure
        connection.select_value("SELECT pg_advisory_unlock(#{LOCK})") if @owner
      end

      def preflight
        Snapshot.new(output: @output).validate!
      rescue Snapshot::Invalid => e
        raise Failed, e.message, cause: nil
      end

      # After commit. Redis also carries Action Cable, so name every step that failed.
      def finish_failed
        failures = []
        failures << 'Clearing live sync state failed' if @clear_failed
        if @disconnects_failed.positive?
          failures << "#{@disconnects_failed} of #{@sessions} live-client disconnects failed"
        end
        raise Failed, "#{failures.join(' and ')} (elapsed #{elapsed}s); #{@outcome}. " \
                      "Check Redis, then run `bin/rails runner 'Sync::Store.clear!'`. #{advice}"
      end

      # The dataset is committed by now. A Redis failure must not skip the disconnects, which
      # stop open tabs acting on old IDs, so report it and fail once they are sent.
      def clear_sync_store
        Sync::Store.clear!
      rescue StandardError => e
        @clear_failed = true
        Rails.error.report(e, handled: true, source: 'dogfood.reset.clear_sync_store')
      end

      # Try every session: one failure must not leave later tabs connected to old IDs. The strict
      # form raises, so a failed publish is counted rather than swallowed by Session's report.
      def disconnect_all(sessions)
        @sessions = sessions.size
        sessions.each do |session|
          session.disconnect_clients!
        rescue StandardError => e
          @disconnects_failed += 1
          Rails.error.report(e, handled: true, source: 'dogfood.reset.disconnect_clients')
        end
      end

      def progress(stage)
        @stage = stage
        @output.puts "#{stage} (elapsed #{elapsed}s)"
        @output.flush
      end

      def replace(connection)
        ApplicationRecord.transaction do |transaction|
          transaction.after_rollback { @outcome = 'replacement rolled back' }
          # Reconnecting during a long fetch would have lost the session lock.
          raise 'Lost reset lock' if connection.select_value('SELECT pg_backend_pid()') != @owner

          # Another reset may have finished during the fetch.
          check_replaceable!

          # The drain admits no sign-in, so these are every session TRUNCATE removes.
          sessions = Session.preload(:user).to_a
          # Solid Cache is truncated transactionally. Redis is not: retire the old heads and
          # field locks only on commit, before the loader's Sync::Buffer flushes new signals.
          # A disconnect can't be undone either, so a rollback leaves live tabs connected. Our
          # caller still holds Maintenance, so no tab acts on the new dataset before this.
          transaction.after_commit do
            @committed = true
            @outcome = "replacement committed as dataset #{@dataset.id}"
            clear_sync_store
            progress 'Disconnecting live clients'
            disconnect_all(sessions)
          end
          progress 'Clearing disposable data'
          RetiredApiKey.retire_all!
          tables = (DISPOSABLE & connection.tables).map { connection.quote_table_name(it) }
          connection.execute("TRUNCATE TABLE #{tables.join(', ')}")
          @stage = nil
          @dataset = @snapshot.load!
          @dataset.update!(permanent: true) if !Dataset.disposable?
          progress 'Restoring board positions'
          restore_positions(connection)
          progress 'Committing replacement'
          @outcome = "check whether dataset #{@dataset.id} committed"
          @dataset
        end
      end

      # TRUNCATE holds exclusive table locks until commit. Number each shared column in
      # Card.in_board_order without changing imported timestamps or recording local edits.
      def restore_positions(connection)
        restored = connection.select_value(<<~SQL.squish)
          WITH positions AS (
            SELECT cards.id, row_number() OVER (
              PARTITION BY transitions.to_state ORDER BY cards.created_at DESC, cards.id DESC
            ) AS position
            FROM cards JOIN transitions ON transitions.stateable_id = cards.id
            WHERE transitions.stateable_type = 'Card' AND transitions.most_recent
              AND cards.closed_at IS NULL
          ), restored AS (
            UPDATE cards SET board_position = positions.position
            FROM positions WHERE cards.id = positions.id
            RETURNING cards.board_position = positions.position AS correct
          )
          SELECT count(*) FROM restored WHERE correct
        SQL
        raise 'Incomplete board order' if restored != Card.where(closed_at: nil).count
      end
  end
end
