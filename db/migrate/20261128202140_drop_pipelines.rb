# frozen_string_literal: true

class DropPipelines < ActiveRecord::Migration[8.1]
  def change
    remove_reference :transitions, :pipeline, type: :uuid, null: true,
                                              foreign_key: { on_delete: :nullify }, index: true

    drop_table :pipelines, id: :uuid do |t|
      t.references :project, type: :uuid, null: true, foreign_key: true
      t.string :name, null: false
      t.integer :position, null: false
      t.datetime :archived_at
      t.timestamps
      t.index %i[project_id name], unique: true, where: 'archived_at IS NULL'
    end
  end
end
