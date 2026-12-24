# frozen_string_literal: true

# One card must be finished before another. Deleting either card takes the link with it.
class CreateCardDependencies < ActiveRecord::Migration[8.1]
  def change
    create_table :card_dependencies, id: :uuid do |t|
      t.references :blocker, type: :uuid, null: false, index: false,
                             foreign_key: { to_table: :cards, on_delete: :cascade }
      t.references :blocked, type: :uuid, null: false,
                             foreign_key: { to_table: :cards, on_delete: :cascade }
      t.timestamps
      t.index %i[blocker_id blocked_id], unique: true
      t.check_constraint 'blocker_id <> blocked_id', name: 'card_dependencies_between_two_cards'
    end
  end
end
