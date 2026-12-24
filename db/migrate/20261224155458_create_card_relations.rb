# frozen_string_literal: true

# Two cards linked for context, stored one way round so that the pair can only be there once.
# Deleting either card takes the link with it.
class CreateCardRelations < ActiveRecord::Migration[8.1]
  def change
    create_table :card_relations, id: :uuid do |t|
      t.references :first, type: :uuid, null: false, index: false,
                           foreign_key: { to_table: :cards, on_delete: :cascade }
      t.references :second, type: :uuid, null: false,
                            foreign_key: { to_table: :cards, on_delete: :cascade }
      t.timestamps
      t.index %i[first_id second_id], unique: true
      t.check_constraint 'first_id < second_id', name: 'card_relations_one_way_round'
    end
  end
end
