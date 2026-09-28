# frozen_string_literal: true

# The Workroom credential broker's tables (joelmoss/workroom#250). Token columns are text because
# Active Record Encryption stores ciphertext with its headers.
class CreateWorkroomBrokerTables < ActiveRecord::Migration[8.1]
  def change
    create_table :github_identities do |t|
      t.references :user, null: false, foreign_key: true, index: { unique: true }
      t.bigint :github_user_id, null: false, index: { unique: true }
      t.string :login, null: false
      t.text :access_token
      t.datetime :access_token_expires_at
      t.text :refresh_token
      t.datetime :refresh_token_expires_at
      t.integer :token_generation, null: false, default: 0
      t.timestamps
    end

    create_table :devices do |t|
      t.references :user, null: false, foreign_key: true
      t.string :name, null: false
      t.jsonb :public_jwk, null: false
      t.string :jwk_thumbprint, null: false, index: { unique: true }
      t.datetime :last_used_at
      t.datetime :removed_at
      t.string :removed_scope
      t.timestamps
    end

    create_table :workroom_grants do |t|
      t.references :user, null: false, foreign_key: true
      t.references :device, null: false, foreign_key: true
      t.uuid :workroom_id, null: false
      t.bigint :repository_id, null: false, index: true
      t.string :repository_full_name, null: false
      t.bigint :installation_id, null: false
      t.string :enrolment_code_digest, index: { unique: true }
      t.datetime :enrolment_code_expires_at
      t.jsonb :agent_jwk
      t.string :agent_jwk_thumbprint, index: { unique: true }
      t.datetime :enrolled_at
      t.datetime :push_checked_at
      t.string :state, null: false, default: 'pending'
      t.string :state_reason
      t.datetime :state_changed_at
      t.timestamps

      t.index %i[device_id state]
      t.index %i[user_id state]
    end

    create_table :issued_tokens do |t|
      t.references :workroom_grant, null: false, foreign_key: true, index: false
      t.text :token, null: false
      t.datetime :expires_at, null: false
      t.datetime :revoke_requested_at
      t.datetime :revoke_enqueued_at
      t.datetime :revoked_at
      t.timestamps

      t.index %i[workroom_grant_id expires_at]
      t.index :revoke_requested_at, where: 'revoked_at IS NULL',
                                    name: 'index_issued_tokens_awaiting_revocation'
    end

    # Append-only audit of sensitive broker events. No foreign keys: a row outlives the user,
    # device or grant it describes.
    create_table :broker_events do |t|
      t.uuid :user_id, index: true
      t.uuid :device_id
      t.uuid :workroom_grant_id
      t.string :action, null: false
      t.jsonb :metadata, null: false, default: {}
      t.datetime :created_at, null: false, index: true
    end
  end
end
