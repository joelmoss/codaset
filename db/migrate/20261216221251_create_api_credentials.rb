# frozen_string_literal: true

class CreateApiCredentials < ActiveRecord::Migration[8.1]
  def change
    create_table :api_credentials, id: :uuid do |t|
      t.string :token_digest, null: false
      t.string :operator_digest, null: false
      t.datetime :revoked_at
      t.timestamps
    end
    add_index :api_credentials, :token_digest, unique: true
  end
end
