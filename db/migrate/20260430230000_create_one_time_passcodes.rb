# frozen_string_literal: true

class CreateOneTimePasscodes < ActiveRecord::Migration[8.1]
  def change
    create_table :one_time_passcodes do |t|
      t.string :email_address, null: false
      t.string :code_digest, null: false
      t.datetime :expires_at, null: false
      t.integer :attempts, null: false, default: 0
      t.datetime :used_at
      t.string :ip_address
      t.string :user_agent

      t.timestamps

      t.index :email_address
      t.index :expires_at
    end
  end
end
