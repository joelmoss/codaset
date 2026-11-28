# frozen_string_literal: true

class CreateStatusRoles < ActiveRecord::Migration[8.1]
  def change
    create_table :status_roles do |t|
      t.references :status, null: false, foreign_key: true, type: :uuid, index: false
      t.references :role, null: false, foreign_key: true, type: :uuid

      t.timestamps
    end
    add_index :status_roles, %i[status_id role_id], unique: true
  end
end
