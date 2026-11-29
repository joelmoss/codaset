# frozen_string_literal: true

class CreateWorkflowEvents < ActiveRecord::Migration[8.1]
  def change
    create_table :workflow_events do |t|
      t.references :workflow, type: :uuid, null: false, foreign_key: true
      t.references :actor, type: :uuid, foreign_key: { to_table: :users, on_delete: :nullify }
      t.string :action, null: false
      t.jsonb :details, null: false, default: {}
      t.datetime :created_at, null: false
    end
  end
end
