# frozen_string_literal: true

class CreateOutcomes < ActiveRecord::Migration[8.1]
  def change
    create_table :outcomes do |t|
      t.references :workflow, type: :uuid, null: false, foreign_key: true
      t.string :name, null: false
      t.boolean :success, null: false, default: false
      t.integer :position, null: false
      t.datetime :archived_at
      t.timestamps
    end
  end
end
