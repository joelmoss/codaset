# frozen_string_literal: true

class CreateStatuses < ActiveRecord::Migration[8.1]
  def change
    create_table :statuses do |t|
      t.references :workflow, type: :uuid, null: false, foreign_key: true
      t.references :stage, type: :uuid, null: true, foreign_key: true
      t.string :name, null: false
      t.integer :category, null: false
      t.string :colour, null: false
      t.integer :position, null: false
      t.datetime :archived_at
      t.timestamps
    end
  end
end
