# frozen_string_literal: true

class CreateApiMutations < ActiveRecord::Migration[8.1]
  def change
    create_table :api_mutations, id: :uuid do |t|
      t.references :dataset, type: :uuid, null: false, foreign_key: { on_delete: :cascade }
      t.references :actor, type: :uuid, null: false,
                           foreign_key: { to_table: :users, on_delete: :cascade }
      t.string :operation, :key, :fingerprint, null: false
      t.jsonb :result
      t.timestamps
      t.index %i[dataset_id actor_id operation key], unique: true
    end
  end
end
