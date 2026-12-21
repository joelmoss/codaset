# frozen_string_literal: true

class CreateOauthGrants < ActiveRecord::Migration[8.1]
  def change
    create_table :oauth_applications, id: :uuid do |t|
      t.string :name, null: false
      t.string :uid, null: false, index: { unique: true }
      t.string :secret
      t.boolean :confidential, null: false, default: false
      t.text :redirect_uri, null: false
      t.string :scopes, null: false
      t.timestamps
    end

    # One consent per installation. Users are replaced on reset, grants are not.
    create_table :oauth_grants, id: :uuid do |t|
      t.references :application, type: :uuid, null: false,
                                 foreign_key: { to_table: :oauth_applications }
      t.string :email_address, null: false, index: true
      t.string :resource, null: false
      t.string :permissions, null: false
      t.datetime :revoked_at
      t.timestamps
    end

    create_table :oauth_access_grants, id: :uuid do |t|
      credentials(t)
      t.datetime :created_at, null: false
      t.datetime :revoked_at
      t.text :redirect_uri, null: false
      t.string :code_challenge, null: false
      t.string :code_challenge_method, null: false
    end

    create_table :oauth_access_tokens, id: :uuid do |t|
      credentials(t)
      t.datetime :created_at, null: false
      t.datetime :revoked_at
      t.string :refresh_token, null: false, index: { unique: true }
    end
  end

  private

    def credentials(table)
      table.references :application, type: :uuid, null: false,
                                     foreign_key: { to_table: :oauth_applications }
      table.references :resource_owner, type: :uuid, null: false,
                                        foreign_key: { to_table: :oauth_grants }
      table.string :token, null: false, index: { unique: true }
      table.integer :expires_in, null: false
      table.string :scopes, null: false
    end
end
