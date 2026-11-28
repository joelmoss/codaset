# frozen_string_literal: true

# Codaset's own organisation, which owns the templates (ADR 0004). It has no creator: nobody
# signed up to make it.
class AddCodasetToOrganisations < ActiveRecord::Migration[8.1]
  def change
    add_column :organisations, :codaset, :boolean, default: false, null: false
    add_index :organisations, :codaset, unique: true, where: 'codaset'
    change_column_null :organisations, :creator_id, true
  end
end
