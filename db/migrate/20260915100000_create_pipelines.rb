# frozen_string_literal: true

class CreatePipelines < ActiveRecord::Migration[8.1]
  def change
    create_table :pipelines, id: :uuid do |t|
      # NULL project_id marks a system pipeline: the built-in set, shared by every card that has
      # no project of its own. Projects own copies rather than referencing these.
      t.references :project, type: :uuid, null: true, foreign_key: true
      t.string :name, null: false
      t.integer :position, null: false
      t.datetime :archived_at
      t.timestamps
    end

    # Partial, so an archived `review` can sit beside a freshly created one. Pipeline's own
    # uniqueness validation is scoped to `active` to match; an unconditional one would reject the
    # reuse this index exists to allow.
    add_index :pipelines, %i[project_id name], unique: true, where: 'archived_at IS NULL'
  end
end
