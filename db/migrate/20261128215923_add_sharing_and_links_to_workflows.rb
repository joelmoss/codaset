# frozen_string_literal: true

# Sharing, linked copies and versions (ADR 0004, #89). A linked copy records its source and the
# source version it is at; `source_version` being set is what makes it linked, so a copy whose
# source was destroyed with its organisation stays linked. Each part of a copy records the id of
# the part it was copied from, without a foreign key, so an update matches parts by identity
# rather than by name and a source part can be destroyed without touching the copy.
class AddSharingAndLinksToWorkflows < ActiveRecord::Migration[8.1]
  def change
    change_table :workflows, bulk: true do |t|
      t.integer :sharing, default: 0, null: false
      t.integer :version, default: 0, null: false
      t.integer :source_version
      t.string :template_key
      t.index :template_key, unique: true, where: 'template_key IS NOT NULL'
    end
    add_reference :workflows, :source, type: :uuid, foreign_key: { to_table: :workflows,
                                                                   on_delete: :nullify }

    %i[statuses stages outcomes roles].each { add_column it, :source_id, :uuid }
    add_column :statuses, :own_colour, :boolean, default: false, null: false
    add_column :workflow_events, :version, :integer
  end
end
