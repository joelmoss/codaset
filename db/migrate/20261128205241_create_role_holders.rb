# frozen_string_literal: true

class CreateRoleHolders < ActiveRecord::Migration[8.1]
  def change
    create_table :role_holders do |t|
      t.references :role, null: false, foreign_key: true, type: :uuid, index: false
      t.references :organisation_membership, null: false, type: :uuid,
                                             foreign_key: { on_delete: :cascade }

      t.timestamps
    end
    add_index :role_holders, %i[role_id organisation_membership_id], unique: true
  end
end
