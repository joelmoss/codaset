# frozen_string_literal: true

# Workroom retired the credential broker (joelmoss/workroom ADR 0049): a remote provider's host now
# uses that provider's own GitHub credentials, so nothing reads these tables. Children first, for
# the foreign keys. Irreversible on purpose: the rows held GitHub tokens, and none come back.
class DropWorkroomBrokerTables < ActiveRecord::Migration[8.1]
  def up
    drop_table :issued_tokens
    drop_table :workroom_grants
    drop_table :devices
    drop_table :github_identities
    drop_table :broker_events
  end

  def down = raise ActiveRecord::IrreversibleMigration
end
