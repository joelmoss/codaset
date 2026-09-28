# frozen_string_literal: true

# Solid Cache's table, in the primary database. `id: :bigint` opts out of the UUID v7 default:
# Solid Cache trims by ascending id, and its own schema uses an integer key.
class CreateSolidCacheEntries < ActiveRecord::Migration[8.1]
  def change
    create_table :solid_cache_entries, id: :bigint do |t|
      t.binary :key, limit: 1024, null: false
      t.binary :value, limit: 536_870_912, null: false
      t.datetime :created_at, null: false
      t.bigint :key_hash, null: false
      t.integer :byte_size, null: false

      t.index :byte_size
      t.index %i[key_hash byte_size]
      t.index :key_hash, unique: true
    end
  end
end
