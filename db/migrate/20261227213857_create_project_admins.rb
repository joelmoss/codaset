# frozen_string_literal: true

class CreateProjectAdmins < ActiveRecord::Migration[8.1]
  def change
    create_table :project_admins do |t|
      t.references :project, null: false, type: :uuid, index: false,
                             foreign_key: { on_delete: :cascade }
      t.references :organisation_membership, null: false, type: :uuid,
                                             foreign_key: { on_delete: :cascade }

      t.timestamps
    end
    add_index :project_admins, %i[project_id organisation_membership_id], unique: true
  end
end
