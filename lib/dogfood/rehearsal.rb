# frozen_string_literal: true

module Dogfood
  # Shadow the live tables on this connection only. Even a rolled-back DELETE would block
  # ordinary writes and a customised workflow must not affect the result of a fresh import.
  class Rehearsal
    def self.run(&)
      ApplicationRecord.transaction(requires_new: true) do
        ApplicationRecord.with_connection do |connection|
          connection.unprepared_statement do
            new(connection).prepare
            ApplicationRecord.uncached(&)
          end
        end
        raise ActiveRecord::Rollback
      end
    end

    def initialize(connection)
      @connection = connection
    end

    def prepare
      tables = @connection.tables
      keys = tables.flat_map { @connection.foreign_keys(it) }
      tables.each do |table|
        name = @connection.quote_table_name(table)
        @connection.execute("CREATE TEMP TABLE #{name} (LIKE #{name} INCLUDING ALL) ON COMMIT DROP")
      end
      # LIKE copies unique indexes and checks but not referential constraints. Restrict lookup
      # to temporary relations before restoring those constraints and invoking the real loader.
      @connection.execute('SET LOCAL search_path TO pg_temp')
      keys.each do |key|
        @connection.add_foreign_key(key.from_table, key.to_table, **key.options)
      end
    end
  end
end
