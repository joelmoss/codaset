# frozen_string_literal: true

class AddCardActivityAndImportFacts < ActiveRecord::Migration[8.1]
  def change
    change_table :cards, bulk: true do |t|
      # The default covers inserts from the previous release while a deploy is in progress.
      t.datetime :activity_at, default: -> { 'CURRENT_TIMESTAMP' }
      t.boolean :closed_at_unknown, default: false, null: false
    end
    reversible do |dir|
      dir.up { execute 'UPDATE cards SET activity_at = updated_at' }
    end
    change_column_null :cards, :activity_at, false
    add_index :cards, %i[activity_at id]
    change_table :card_sources, bulk: true do |t|
      t.string :initial_status
      t.references :source_closed_by, type: :uuid, foreign_key: { to_table: :users }
    end
  end
end
