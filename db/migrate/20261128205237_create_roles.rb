# frozen_string_literal: true

class CreateRoles < ActiveRecord::Migration[8.1]
  def change
    create_table :roles do |t|
      t.references :workflow, null: false, foreign_key: true, type: :uuid
      t.string :name, null: false
      t.integer :position, null: false
      t.datetime :archived_at

      t.timestamps
    end
  end
end
