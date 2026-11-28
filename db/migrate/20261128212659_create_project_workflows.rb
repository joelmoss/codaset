# frozen_string_literal: true

# A project uses one or more workflows (ADR 0004), its default among them.
class CreateProjectWorkflows < ActiveRecord::Migration[8.1]
  def change
    create_table :project_workflows do |t|
      t.references :project, null: false, foreign_key: { on_delete: :cascade }, type: :uuid,
                             index: false
      t.references :workflow, null: false, foreign_key: true, type: :uuid

      t.timestamps
    end
    add_index :project_workflows, %i[project_id workflow_id], unique: true

    # Every existing project uses its default workflow.
    reversible do |dir|
      dir.up do
        execute <<~SQL.squish
          INSERT INTO project_workflows (project_id, workflow_id, created_at, updated_at)
          SELECT id, default_workflow_id, now(), now() FROM projects
        SQL
      end
    end
  end
end
