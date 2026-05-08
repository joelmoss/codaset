# frozen_string_literal: true

class CreateTransitions < ActiveRecord::Migration[8.1]
  def change
    create_table :transitions, id: :uuid do |t|
      t.string  :stateable_type, null: false
      t.uuid    :stateable_id, null: false
      t.string  :to_state, null: false
      t.boolean :most_recent, null: true # rubocop:disable Rails/ThreeStateBooleanColumn
      t.integer :sort_key, null: false
      t.jsonb   :metadata, null: false, default: {}
      t.timestamps
    end

    # Lookup: "give me all transitions for this record, in order"
    add_index :transitions,
              %i[stateable_type stateable_id sort_key],
              unique: true,
              name: 'idx_transitions_parent_sort_key'

    # Integrity: exactly one most_recent per record
    add_index :transitions,
              %i[stateable_type stateable_id most_recent],
              unique: true,
              where: 'most_recent',
              name: 'idx_transitions_parent_most_recent'

    # Cross-model analytics: "all payments that entered submitted today"
    add_index :transitions,
              %i[stateable_type to_state created_at],
              name: 'idx_transitions_type_state_created'
  end
end
