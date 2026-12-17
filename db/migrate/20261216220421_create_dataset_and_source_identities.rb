# frozen_string_literal: true

class CreateDatasetAndSourceIdentities < ActiveRecord::Migration[8.1]
  def change
    create_table :datasets do |t|
      t.datetime :imported_at, null: false
      t.timestamps
    end
    add_index :datasets, '(true)', unique: true, name: 'one_current_dataset'

    create_table :card_sources do |t|
      t.references :dataset, type: :uuid, null: false, foreign_key: true
      t.references :card, type: :uuid, null: false, index: { unique: true },
                          foreign_key: { on_delete: :cascade }
      t.string :provider, :scope, :external_id, null: false
      t.text :url, null: false
      t.datetime :source_created_at, :source_updated_at, :source_closed_at
      t.timestamps
      t.index %i[provider scope external_id], unique: true
    end

    change_table :comments, bulk: true do |t|
      t.string :source_id
      t.datetime :source_updated_at, :source_edited_at
    end
  end
end
