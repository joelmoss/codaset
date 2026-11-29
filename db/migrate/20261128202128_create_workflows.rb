# frozen_string_literal: true

class CreateWorkflows < ActiveRecord::Migration[8.1]
  def change
    create_table :workflows do |t|
      t.references :organisation, type: :uuid, null: false, foreign_key: true
      t.string :name, null: false
      # The workflow a card with no project starts on. A flag here rather than a pointer on the
      # organisation, so the two tables do not reference each other.
      t.boolean :organisation_default, null: false, default: false
      t.datetime :archived_at
      t.timestamps
    end

    add_index :workflows, :organisation_id, unique: true, where: 'organisation_default',
                                            name: 'index_workflows_on_one_default_per_organisation'
  end
end
