# This file is auto-generated from the current state of the database. Instead
# of editing this file, please use the migrations feature of Active Record to
# incrementally modify your database, and then regenerate this schema definition.
#
# This file is the source Rails uses to define your schema when running `bin/rails
# db:schema:load`. When creating a new database, `bin/rails db:schema:load` tends to
# be faster and is potentially less error prone than running all of your
# migrations from scratch. Old migrations may fail to apply correctly if those
# migrations use external dependencies or application code.
#
# It's strongly recommended that you check this file into your version control system.

ActiveRecord::Schema[8.1].define(version: 2026_10_01_111926) do
  # These are extensions that must be enabled in order to support this database
  enable_extension "pg_catalog.plpgsql"

  create_table "broker_events", id: :uuid, default: -> { "uuidv7()" }, force: :cascade do |t|
    t.uuid "user_id"
    t.uuid "device_id"
    t.uuid "workroom_grant_id"
    t.string "action", null: false
    t.jsonb "metadata", default: {}, null: false
    t.datetime "created_at", null: false
    t.index ["created_at"], name: "index_broker_events_on_created_at"
    t.index ["user_id"], name: "index_broker_events_on_user_id"
  end

  create_table "cards", id: :uuid, default: -> { "uuidv7()" }, force: :cascade do |t|
    t.uuid "assignee_id"
    t.integer "board_position", default: 0, null: false
    t.datetime "closed_at"
    t.uuid "closed_by_id"
    t.integer "closed_reason"
    t.datetime "created_at", null: false
    t.uuid "creator_id", null: false
    t.string "description"
    t.uuid "organisation_id", null: false
    t.uuid "project_id"
    t.string "title"
    t.integer "type"
    t.datetime "updated_at", null: false
    t.index ["assignee_id"], name: "index_cards_on_assignee_id"
    t.index ["closed_by_id"], name: "index_cards_on_closed_by_id"
    t.index ["creator_id"], name: "index_cards_on_creator_id"
    t.index ["organisation_id"], name: "index_cards_on_organisation_id"
    t.index ["project_id"], name: "index_cards_on_project_id"
    t.index ["type"], name: "index_cards_on_type"
  end

  create_table "devices", id: :uuid, default: -> { "uuidv7()" }, force: :cascade do |t|
    t.uuid "user_id", null: false
    t.string "name", null: false
    t.jsonb "public_jwk", null: false
    t.string "jwk_thumbprint", null: false
    t.datetime "last_used_at"
    t.datetime "removed_at"
    t.string "removed_scope"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.string "client"
    t.index ["jwk_thumbprint"], name: "index_devices_on_jwk_thumbprint", unique: true
    t.index ["user_id"], name: "index_devices_on_user_id"
  end

  create_table "github_identities", id: :uuid, default: -> { "uuidv7()" }, force: :cascade do |t|
    t.uuid "user_id", null: false
    t.bigint "github_user_id", null: false
    t.string "login", null: false
    t.text "access_token"
    t.datetime "access_token_expires_at"
    t.text "refresh_token"
    t.datetime "refresh_token_expires_at"
    t.integer "token_generation", default: 0, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["github_user_id"], name: "index_github_identities_on_github_user_id", unique: true
    t.index ["user_id"], name: "index_github_identities_on_user_id", unique: true
  end

  create_table "issued_tokens", id: :uuid, default: -> { "uuidv7()" }, force: :cascade do |t|
    t.uuid "workroom_grant_id", null: false
    t.text "token", null: false
    t.datetime "expires_at", null: false
    t.datetime "revoke_requested_at"
    t.datetime "revoke_enqueued_at"
    t.datetime "revoked_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["revoke_requested_at"], name: "index_issued_tokens_awaiting_revocation", where: "(revoked_at IS NULL)"
    t.index ["workroom_grant_id", "expires_at"], name: "index_issued_tokens_on_workroom_grant_id_and_expires_at"
  end

  create_table "letter_thief_email_messages", id: :uuid, default: -> { "uuidv7()" }, force: :cascade do |t|
    t.string "bcc", array: true
    t.text "body_html"
    t.text "body_text"
    t.string "cc", array: true
    t.string "content_type"
    t.datetime "created_at", null: false
    t.string "from", array: true
    t.text "headers"
    t.datetime "intercepted_at"
    t.string "sender", array: true
    t.string "subject"
    t.string "to", array: true
    t.datetime "updated_at", null: false
    t.index ["intercepted_at"], name: "index_letter_thief_email_messages_on_intercepted_at"
  end

  create_table "one_time_passcodes", id: :uuid, default: -> { "uuidv7()" }, force: :cascade do |t|
    t.integer "attempts", default: 0, null: false
    t.string "code_digest", null: false
    t.datetime "created_at", null: false
    t.string "email_address", null: false
    t.datetime "expires_at", null: false
    t.string "ip_address"
    t.datetime "updated_at", null: false
    t.datetime "used_at"
    t.string "user_agent"
    t.index ["email_address"], name: "index_one_time_passcodes_on_email_address"
    t.index ["expires_at"], name: "index_one_time_passcodes_on_expires_at"
  end

  create_table "organisation_memberships", id: :uuid, default: -> { "uuidv7()" }, force: :cascade do |t|
    t.datetime "created_at", null: false
    t.uuid "organisation_id", null: false
    t.datetime "updated_at", null: false
    t.uuid "user_id", null: false
    t.index ["organisation_id"], name: "index_organisation_memberships_on_organisation_id"
    t.index ["user_id", "organisation_id"], name: "index_organisation_memberships_on_user_id_and_organisation_id", unique: true
    t.index ["user_id"], name: "index_organisation_memberships_on_user_id"
  end

  create_table "organisations", id: :uuid, default: -> { "uuidv7()" }, force: :cascade do |t|
    t.datetime "created_at", null: false
    t.uuid "creator_id", null: false
    t.string "name"
    t.datetime "updated_at", null: false
    t.boolean "personal", default: false, null: false
    t.index ["creator_id"], name: "index_organisations_on_creator_id"
    t.index ["creator_id"], name: "index_organisations_on_one_personal_per_creator", unique: true, where: "personal"
  end

  create_table "pipelines", id: :uuid, default: -> { "uuidv7()" }, force: :cascade do |t|
    t.datetime "archived_at"
    t.datetime "created_at", null: false
    t.string "name", null: false
    t.integer "position", null: false
    t.uuid "project_id"
    t.datetime "updated_at", null: false
    t.index ["project_id", "name"], name: "index_pipelines_on_project_id_and_name", unique: true, where: "(archived_at IS NULL)"
    t.index ["project_id"], name: "index_pipelines_on_project_id"
  end

  create_table "projects", id: :uuid, default: -> { "uuidv7()" }, force: :cascade do |t|
    t.datetime "created_at", null: false
    t.string "name"
    t.uuid "organisation_id", null: false
    t.datetime "updated_at", null: false
    t.index ["organisation_id", "name"], name: "index_projects_on_organisation_id_and_name", unique: true
  end

  create_table "sessions", id: :uuid, default: -> { "uuidv7()" }, force: :cascade do |t|
    t.datetime "created_at", null: false
    t.string "ip_address"
    t.datetime "updated_at", null: false
    t.string "user_agent"
    t.uuid "user_id", null: false
    t.index ["user_id"], name: "index_sessions_on_user_id"
  end

  create_table "solid_cache_entries", force: :cascade do |t|
    t.binary "key", null: false
    t.binary "value", null: false
    t.datetime "created_at", null: false
    t.bigint "key_hash", null: false
    t.integer "byte_size", null: false
    t.index ["byte_size"], name: "index_solid_cache_entries_on_byte_size"
    t.index ["key_hash", "byte_size"], name: "index_solid_cache_entries_on_key_hash_and_byte_size"
    t.index ["key_hash"], name: "index_solid_cache_entries_on_key_hash", unique: true
  end

  create_table "transitions", id: :uuid, default: -> { "uuidv7()" }, force: :cascade do |t|
    t.datetime "created_at", null: false
    t.jsonb "metadata", default: {}, null: false
    t.boolean "most_recent"
    t.uuid "pipeline_id"
    t.integer "sort_key", null: false
    t.uuid "stateable_id", null: false
    t.string "stateable_type", null: false
    t.string "to_state", null: false
    t.datetime "updated_at", null: false
    t.index ["pipeline_id"], name: "index_transitions_on_pipeline_id"
    t.index ["stateable_type", "stateable_id", "most_recent"], name: "idx_transitions_parent_most_recent", unique: true, where: "most_recent"
    t.index ["stateable_type", "stateable_id", "sort_key"], name: "idx_transitions_parent_sort_key", unique: true
    t.index ["stateable_type", "to_state", "created_at"], name: "idx_transitions_type_state_created"
  end

  create_table "users", id: :uuid, default: -> { "uuidv7()" }, force: :cascade do |t|
    t.datetime "created_at", null: false
    t.string "email_address", null: false
    t.datetime "updated_at", null: false
    t.index ["email_address"], name: "index_users_on_email_address", unique: true
  end

  create_table "workroom_grants", id: :uuid, default: -> { "uuidv7()" }, force: :cascade do |t|
    t.uuid "user_id", null: false
    t.uuid "device_id", null: false
    t.uuid "workroom_id", null: false
    t.bigint "repository_id", null: false
    t.string "repository_full_name", null: false
    t.bigint "installation_id", null: false
    t.string "enrolment_code_digest"
    t.datetime "enrolment_code_expires_at"
    t.jsonb "agent_jwk"
    t.string "agent_jwk_thumbprint"
    t.datetime "enrolled_at"
    t.datetime "push_checked_at"
    t.string "state", default: "pending", null: false
    t.string "state_reason"
    t.datetime "state_changed_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["agent_jwk_thumbprint"], name: "index_workroom_grants_on_agent_jwk_thumbprint", unique: true
    t.index ["device_id", "state"], name: "index_workroom_grants_on_device_id_and_state"
    t.index ["device_id"], name: "index_workroom_grants_on_device_id"
    t.index ["enrolment_code_digest"], name: "index_workroom_grants_on_enrolment_code_digest", unique: true
    t.index ["repository_id"], name: "index_workroom_grants_on_repository_id"
    t.index ["user_id", "state"], name: "index_workroom_grants_on_user_id_and_state"
    t.index ["user_id"], name: "index_workroom_grants_on_user_id"
  end

  add_foreign_key "cards", "organisations"
  add_foreign_key "cards", "projects"
  add_foreign_key "cards", "users", column: "assignee_id"
  add_foreign_key "cards", "users", column: "closed_by_id"
  add_foreign_key "cards", "users", column: "creator_id"
  add_foreign_key "devices", "users"
  add_foreign_key "github_identities", "users"
  add_foreign_key "issued_tokens", "workroom_grants"
  add_foreign_key "organisation_memberships", "organisations"
  add_foreign_key "organisation_memberships", "users"
  add_foreign_key "organisations", "users", column: "creator_id"
  add_foreign_key "pipelines", "projects"
  add_foreign_key "projects", "organisations"
  add_foreign_key "sessions", "users"
  add_foreign_key "transitions", "pipelines", on_delete: :nullify
  add_foreign_key "workroom_grants", "devices"
  add_foreign_key "workroom_grants", "users"
end
