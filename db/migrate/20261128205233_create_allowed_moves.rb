# frozen_string_literal: true

class CreateAllowedMoves < ActiveRecord::Migration[8.1]
  def change
    create_table :allowed_moves do |t|
      t.references :workflow, null: false, foreign_key: true, type: :uuid
      t.references :from_status, null: false, foreign_key: { to_table: :statuses }, type: :uuid,
                                 index: false
      t.references :to_status, null: false, foreign_key: { to_table: :statuses }, type: :uuid

      t.timestamps
    end
    add_index :allowed_moves, %i[from_status_id to_status_id], unique: true
  end
end
