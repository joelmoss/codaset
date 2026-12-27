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

ActiveRecord::Schema[8.1].define(version: 2026_12_27_213857) do
  # These are extensions that must be enabled in order to support this database
  enable_extension "pg_catalog.plpgsql"

  create_table "allowed_moves", id: :uuid, default: -> { "uuidv7()" }, force: :cascade do |t|
    t.uuid "workflow_id", null: false
    t.uuid "from_status_id", null: false
    t.uuid "to_status_id", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["from_status_id", "to_status_id"], name: "index_allowed_moves_on_from_status_id_and_to_status_id", unique: true
    t.index ["to_status_id"], name: "index_allowed_moves_on_to_status_id"
    t.index ["workflow_id"], name: "index_allowed_moves_on_workflow_id"
  end

  create_table "api_credentials", id: :uuid, default: -> { "uuidv7()" }, force: :cascade do |t|
    t.string "token_digest", null: false
    t.string "operator_digest", null: false
    t.datetime "revoked_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["token_digest"], name: "index_api_credentials_on_token_digest", unique: true
  end

  create_table "api_mutations", id: :uuid, default: -> { "uuidv7()" }, force: :cascade do |t|
    t.uuid "dataset_id", null: false
    t.uuid "actor_id", null: false
    t.string "operation", null: false
    t.string "key", null: false
    t.string "fingerprint", null: false
    t.jsonb "result"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["actor_id"], name: "index_api_mutations_on_actor_id"
    t.index ["dataset_id", "actor_id", "operation", "key"], name: "idx_on_dataset_id_actor_id_operation_key_b7b82607a1", unique: true
    t.index ["dataset_id"], name: "index_api_mutations_on_dataset_id"
  end

  create_table "card_dependencies", id: :uuid, default: -> { "uuidv7()" }, force: :cascade do |t|
    t.uuid "blocker_id", null: false
    t.uuid "blocked_id", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["blocked_id"], name: "index_card_dependencies_on_blocked_id"
    t.index ["blocker_id", "blocked_id"], name: "index_card_dependencies_on_blocker_id_and_blocked_id", unique: true
    t.check_constraint "blocker_id <> blocked_id", name: "card_dependencies_between_two_cards"
  end

  create_table "card_events", id: :uuid, default: -> { "uuidv7()" }, force: :cascade do |t|
    t.uuid "card_id", null: false
    t.uuid "actor_id"
    t.string "action", null: false
    t.jsonb "details", default: {}, null: false
    t.datetime "created_at", null: false
    t.index ["actor_id"], name: "index_card_events_on_actor_id"
    t.index ["card_id"], name: "index_card_events_on_card_id"
  end

  create_table "card_numbers", id: :uuid, default: -> { "uuidv7()" }, force: :cascade do |t|
    t.uuid "project_id", null: false
    t.uuid "card_id"
    t.integer "place", null: false
    t.boolean "current", default: true, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["card_id"], name: "index_card_numbers_on_card_id"
    t.index ["card_id"], name: "index_card_numbers_on_current_card", unique: true, where: "current"
    t.index ["project_id", "card_id"], name: "index_card_numbers_on_project_id_and_card_id", unique: true
    t.index ["project_id", "place"], name: "index_card_numbers_on_project_id_and_place", unique: true
  end

  create_table "card_relations", id: :uuid, default: -> { "uuidv7()" }, force: :cascade do |t|
    t.uuid "first_id", null: false
    t.uuid "second_id", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["first_id", "second_id"], name: "index_card_relations_on_first_id_and_second_id", unique: true
    t.index ["second_id"], name: "index_card_relations_on_second_id"
    t.check_constraint "first_id < second_id", name: "card_relations_one_way_round"
  end

  create_table "card_sources", id: :uuid, default: -> { "uuidv7()" }, force: :cascade do |t|
    t.uuid "dataset_id", null: false
    t.uuid "card_id", null: false
    t.string "provider", null: false
    t.string "scope", null: false
    t.string "external_id", null: false
    t.text "url", null: false
    t.datetime "source_created_at"
    t.datetime "source_updated_at"
    t.datetime "source_closed_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.string "initial_status"
    t.uuid "source_closed_by_id"
    t.index ["card_id"], name: "index_card_sources_on_card_id", unique: true
    t.index ["dataset_id"], name: "index_card_sources_on_dataset_id"
    t.index ["provider", "scope", "external_id"], name: "index_card_sources_on_provider_and_scope_and_external_id", unique: true
    t.index ["source_closed_by_id"], name: "index_card_sources_on_source_closed_by_id"
  end

  create_table "cards", id: :uuid, default: -> { "uuidv7()" }, force: :cascade do |t|
    t.uuid "assignee_id"
    t.integer "board_position", default: 0, null: false
    t.datetime "closed_at"
    t.uuid "closed_by_id"
    t.datetime "created_at", null: false
    t.uuid "creator_id", null: false
    t.string "description"
    t.uuid "organisation_id", null: false
    t.uuid "project_id"
    t.string "title"
    t.integer "type"
    t.datetime "updated_at", null: false
    t.uuid "outcome_id"
    t.bigint "history_seq", default: 0, null: false
    t.datetime "activity_at", default: -> { "CURRENT_TIMESTAMP" }, null: false
    t.boolean "closed_at_unknown", default: false, null: false
    t.uuid "parent_id"
    t.integer "child_position"
    t.index ["activity_at", "id"], name: "index_cards_on_activity_at_and_id"
    t.index ["assignee_id"], name: "index_cards_on_assignee_id"
    t.index ["closed_by_id"], name: "index_cards_on_closed_by_id"
    t.index ["creator_id"], name: "index_cards_on_creator_id"
    t.index ["organisation_id"], name: "index_cards_on_organisation_id"
    t.index ["outcome_id"], name: "index_cards_on_outcome_id"
    t.index ["parent_id", "child_position"], name: "index_cards_on_parent_id_and_child_position"
    t.index ["project_id"], name: "index_cards_on_project_id"
    t.index ["type"], name: "index_cards_on_type"
    t.check_constraint "parent_id <> id", name: "cards_parent_is_another_card"
  end

  create_table "comments", id: :uuid, default: -> { "uuidv7()" }, force: :cascade do |t|
    t.uuid "card_id", null: false
    t.uuid "author_id", null: false
    t.text "body", null: false
    t.datetime "edited_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.string "source_id"
    t.datetime "source_updated_at"
    t.datetime "source_edited_at"
    t.index ["author_id"], name: "index_comments_on_author_id"
    t.index ["card_id", "created_at"], name: "index_comments_on_card_id_and_created_at"
  end

  create_table "datasets", id: :uuid, default: -> { "uuidv7()" }, force: :cascade do |t|
    t.datetime "imported_at", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.boolean "permanent", default: false, null: false
    t.index "(true)", name: "one_current_dataset", unique: true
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

  create_table "oauth_access_grants", id: :uuid, default: -> { "uuidv7()" }, force: :cascade do |t|
    t.uuid "application_id", null: false
    t.uuid "resource_owner_id", null: false
    t.string "token", null: false
    t.integer "expires_in", null: false
    t.string "scopes", null: false
    t.datetime "created_at", null: false
    t.datetime "revoked_at"
    t.text "redirect_uri", null: false
    t.string "code_challenge", null: false
    t.string "code_challenge_method", null: false
    t.index ["application_id"], name: "index_oauth_access_grants_on_application_id"
    t.index ["resource_owner_id"], name: "index_oauth_access_grants_on_resource_owner_id"
    t.index ["token"], name: "index_oauth_access_grants_on_token", unique: true
  end

  create_table "oauth_access_tokens", id: :uuid, default: -> { "uuidv7()" }, force: :cascade do |t|
    t.uuid "application_id", null: false
    t.uuid "resource_owner_id", null: false
    t.string "token", null: false
    t.integer "expires_in", null: false
    t.string "scopes", null: false
    t.datetime "created_at", null: false
    t.datetime "revoked_at"
    t.string "refresh_token", null: false
    t.index ["application_id"], name: "index_oauth_access_tokens_on_application_id"
    t.index ["refresh_token"], name: "index_oauth_access_tokens_on_refresh_token", unique: true
    t.index ["resource_owner_id"], name: "index_oauth_access_tokens_on_resource_owner_id"
    t.index ["token"], name: "index_oauth_access_tokens_on_token", unique: true
  end

  create_table "oauth_applications", id: :uuid, default: -> { "uuidv7()" }, force: :cascade do |t|
    t.string "name", null: false
    t.string "uid", null: false
    t.string "secret"
    t.boolean "confidential", default: false, null: false
    t.text "redirect_uri", null: false
    t.string "scopes", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["uid"], name: "index_oauth_applications_on_uid", unique: true
  end

  create_table "oauth_grants", id: :uuid, default: -> { "uuidv7()" }, force: :cascade do |t|
    t.uuid "application_id", null: false
    t.string "email_address", null: false
    t.string "resource", null: false
    t.string "permissions", null: false
    t.datetime "revoked_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["application_id"], name: "index_oauth_grants_on_application_id"
    t.index ["email_address"], name: "index_oauth_grants_on_email_address"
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
    t.boolean "admin", default: false, null: false
    t.index ["organisation_id"], name: "index_organisation_memberships_on_organisation_id"
    t.index ["user_id", "organisation_id"], name: "index_organisation_memberships_on_user_id_and_organisation_id", unique: true
    t.index ["user_id"], name: "index_organisation_memberships_on_user_id"
  end

  create_table "organisations", id: :uuid, default: -> { "uuidv7()" }, force: :cascade do |t|
    t.datetime "created_at", null: false
    t.uuid "creator_id"
    t.string "name"
    t.datetime "updated_at", null: false
    t.boolean "personal", default: false, null: false
    t.boolean "members_manage_workflows", default: false, null: false
    t.boolean "codaset", default: false, null: false
    t.index ["codaset"], name: "index_organisations_on_codaset", unique: true, where: "codaset"
    t.index ["creator_id"], name: "index_organisations_on_creator_id"
    t.index ["creator_id"], name: "index_organisations_on_one_personal_per_creator", unique: true, where: "personal"
  end

  create_table "outcomes", id: :uuid, default: -> { "uuidv7()" }, force: :cascade do |t|
    t.uuid "workflow_id", null: false
    t.string "name", null: false
    t.boolean "success", default: false, null: false
    t.integer "position", null: false
    t.datetime "archived_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.uuid "source_id"
    t.index ["workflow_id"], name: "index_outcomes_on_workflow_id"
  end

  create_table "project_admins", id: :uuid, default: -> { "uuidv7()" }, force: :cascade do |t|
    t.uuid "project_id", null: false
    t.uuid "organisation_membership_id", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["organisation_membership_id"], name: "index_project_admins_on_organisation_membership_id"
    t.index ["project_id", "organisation_membership_id"], name: "idx_on_project_id_organisation_membership_id_1d335d59e8", unique: true
  end

  create_table "project_codes", id: :uuid, default: -> { "uuidv7()" }, force: :cascade do |t|
    t.uuid "organisation_id", null: false
    t.uuid "project_id", null: false
    t.string "code", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["organisation_id", "code"], name: "index_project_codes_on_organisation_id_and_code", unique: true
    t.index ["project_id"], name: "index_project_codes_on_project_id"
  end

  create_table "project_workflows", id: :uuid, default: -> { "uuidv7()" }, force: :cascade do |t|
    t.uuid "project_id", null: false
    t.uuid "workflow_id", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["project_id", "workflow_id"], name: "index_project_workflows_on_project_id_and_workflow_id", unique: true
    t.index ["workflow_id"], name: "index_project_workflows_on_workflow_id"
  end

  create_table "projects", id: :uuid, default: -> { "uuidv7()" }, force: :cascade do |t|
    t.datetime "created_at", null: false
    t.string "name"
    t.uuid "organisation_id", null: false
    t.datetime "updated_at", null: false
    t.uuid "default_workflow_id", null: false
    t.string "code", null: false
    t.index ["default_workflow_id"], name: "index_projects_on_default_workflow_id"
    t.index ["organisation_id", "name"], name: "index_projects_on_organisation_id_and_name", unique: true
  end

  create_table "retired_api_keys", primary_key: "digest", id: :string, force: :cascade do |t|
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
  end

  create_table "role_holders", id: :uuid, default: -> { "uuidv7()" }, force: :cascade do |t|
    t.uuid "role_id", null: false
    t.uuid "organisation_membership_id", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["organisation_membership_id"], name: "index_role_holders_on_organisation_membership_id"
    t.index ["role_id", "organisation_membership_id"], name: "index_role_holders_on_role_id_and_organisation_membership_id", unique: true
  end

  create_table "roles", id: :uuid, default: -> { "uuidv7()" }, force: :cascade do |t|
    t.uuid "workflow_id", null: false
    t.string "name", null: false
    t.integer "position", null: false
    t.datetime "archived_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.uuid "source_id"
    t.index ["workflow_id"], name: "index_roles_on_workflow_id"
  end

  create_table "sessions", id: :uuid, default: -> { "uuidv7()" }, force: :cascade do |t|
    t.datetime "created_at", null: false
    t.string "ip_address"
    t.datetime "updated_at", null: false
    t.string "user_agent"
    t.uuid "user_id", null: false
    t.index ["user_id"], name: "index_sessions_on_user_id"
  end

  create_table "solid_cache_entries", id: :uuid, default: -> { "uuidv7()" }, force: :cascade do |t|
    t.binary "key", null: false
    t.binary "value", null: false
    t.datetime "created_at", null: false
    t.bigint "key_hash", null: false
    t.integer "byte_size", null: false
    t.index ["byte_size"], name: "index_solid_cache_entries_on_byte_size"
    t.index ["key_hash", "byte_size"], name: "index_solid_cache_entries_on_key_hash_and_byte_size"
    t.index ["key_hash"], name: "index_solid_cache_entries_on_key_hash", unique: true
  end

  create_table "stages", id: :uuid, default: -> { "uuidv7()" }, force: :cascade do |t|
    t.uuid "workflow_id", null: false
    t.string "name", null: false
    t.integer "position", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.uuid "source_id"
    t.index ["workflow_id"], name: "index_stages_on_workflow_id"
  end

  create_table "status_roles", id: :uuid, default: -> { "uuidv7()" }, force: :cascade do |t|
    t.uuid "status_id", null: false
    t.uuid "role_id", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["role_id"], name: "index_status_roles_on_role_id"
    t.index ["status_id", "role_id"], name: "index_status_roles_on_status_id_and_role_id", unique: true
  end

  create_table "statuses", id: :uuid, default: -> { "uuidv7()" }, force: :cascade do |t|
    t.uuid "workflow_id", null: false
    t.uuid "stage_id"
    t.string "name", null: false
    t.integer "category", null: false
    t.string "colour", null: false
    t.integer "position", null: false
    t.datetime "archived_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.boolean "final", default: false, null: false
    t.uuid "closes_with_outcome_id"
    t.boolean "requires_assignee", default: false, null: false
    t.integer "card_limit"
    t.boolean "card_limit_blocks", default: false, null: false
    t.uuid "source_id"
    t.boolean "own_colour", default: false, null: false
    t.index ["closes_with_outcome_id"], name: "index_statuses_on_closes_with_outcome_id"
    t.index ["stage_id"], name: "index_statuses_on_stage_id"
    t.index ["workflow_id"], name: "index_statuses_on_workflow_id"
  end

  create_table "transitions", id: :uuid, default: -> { "uuidv7()" }, force: :cascade do |t|
    t.datetime "created_at", null: false
    t.jsonb "metadata", default: {}, null: false
    t.boolean "most_recent"
    t.integer "sort_key", null: false
    t.uuid "stateable_id", null: false
    t.string "stateable_type", null: false
    t.string "to_state", null: false
    t.datetime "updated_at", null: false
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

  create_table "workflow_events", id: :uuid, default: -> { "uuidv7()" }, force: :cascade do |t|
    t.uuid "workflow_id", null: false
    t.uuid "actor_id"
    t.string "action", null: false
    t.jsonb "details", default: {}, null: false
    t.datetime "created_at", null: false
    t.integer "version"
    t.index ["actor_id"], name: "index_workflow_events_on_actor_id"
    t.index ["workflow_id"], name: "index_workflow_events_on_workflow_id"
  end

  create_table "workflows", id: :uuid, default: -> { "uuidv7()" }, force: :cascade do |t|
    t.uuid "organisation_id", null: false
    t.string "name", null: false
    t.boolean "organisation_default", default: false, null: false
    t.datetime "archived_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.integer "movement", default: 0, null: false
    t.integer "sharing", default: 0, null: false
    t.integer "version", default: 0, null: false
    t.integer "source_version"
    t.string "template_key"
    t.uuid "source_id"
    t.index ["organisation_id"], name: "index_workflows_on_one_default_per_organisation", unique: true, where: "organisation_default"
    t.index ["organisation_id"], name: "index_workflows_on_organisation_id"
    t.index ["source_id"], name: "index_workflows_on_source_id"
    t.index ["template_key"], name: "index_workflows_on_template_key", unique: true, where: "(template_key IS NOT NULL)"
  end

  add_foreign_key "allowed_moves", "statuses", column: "from_status_id"
  add_foreign_key "allowed_moves", "statuses", column: "to_status_id"
  add_foreign_key "allowed_moves", "workflows"
  add_foreign_key "api_mutations", "datasets", on_delete: :cascade
  add_foreign_key "api_mutations", "users", column: "actor_id", on_delete: :cascade
  add_foreign_key "card_dependencies", "cards", column: "blocked_id", on_delete: :cascade
  add_foreign_key "card_dependencies", "cards", column: "blocker_id", on_delete: :cascade
  add_foreign_key "card_events", "cards", on_delete: :cascade
  add_foreign_key "card_events", "users", column: "actor_id", on_delete: :nullify
  add_foreign_key "card_numbers", "cards", on_delete: :nullify
  add_foreign_key "card_relations", "cards", column: "first_id", on_delete: :cascade
  add_foreign_key "card_relations", "cards", column: "second_id", on_delete: :cascade
  add_foreign_key "card_sources", "cards", on_delete: :cascade
  add_foreign_key "card_sources", "datasets"
  add_foreign_key "card_sources", "users", column: "source_closed_by_id"
  add_foreign_key "cards", "cards", column: "parent_id", on_delete: :nullify
  add_foreign_key "cards", "organisations"
  add_foreign_key "cards", "outcomes"
  add_foreign_key "cards", "projects"
  add_foreign_key "cards", "users", column: "assignee_id"
  add_foreign_key "cards", "users", column: "closed_by_id"
  add_foreign_key "cards", "users", column: "creator_id"
  add_foreign_key "comments", "cards", on_delete: :cascade
  add_foreign_key "comments", "users", column: "author_id"
  add_foreign_key "oauth_access_grants", "oauth_applications", column: "application_id"
  add_foreign_key "oauth_access_grants", "oauth_grants", column: "resource_owner_id"
  add_foreign_key "oauth_access_tokens", "oauth_applications", column: "application_id"
  add_foreign_key "oauth_access_tokens", "oauth_grants", column: "resource_owner_id"
  add_foreign_key "oauth_grants", "oauth_applications", column: "application_id"
  add_foreign_key "organisation_memberships", "organisations"
  add_foreign_key "organisation_memberships", "users"
  add_foreign_key "organisations", "users", column: "creator_id"
  add_foreign_key "outcomes", "workflows"
  add_foreign_key "project_admins", "organisation_memberships", on_delete: :cascade
  add_foreign_key "project_admins", "projects", on_delete: :cascade
  add_foreign_key "project_codes", "organisations", on_delete: :cascade
  add_foreign_key "project_workflows", "projects", on_delete: :cascade
  add_foreign_key "project_workflows", "workflows"
  add_foreign_key "projects", "organisations"
  add_foreign_key "projects", "workflows", column: "default_workflow_id"
  add_foreign_key "role_holders", "organisation_memberships", on_delete: :cascade
  add_foreign_key "role_holders", "roles"
  add_foreign_key "roles", "workflows"
  add_foreign_key "sessions", "users"
  add_foreign_key "stages", "workflows"
  add_foreign_key "status_roles", "roles"
  add_foreign_key "status_roles", "statuses"
  add_foreign_key "statuses", "outcomes", column: "closes_with_outcome_id"
  add_foreign_key "statuses", "stages"
  add_foreign_key "statuses", "workflows"
  add_foreign_key "workflow_events", "users", column: "actor_id", on_delete: :nullify
  add_foreign_key "workflow_events", "workflows"
  add_foreign_key "workflows", "organisations"
  add_foreign_key "workflows", "workflows", column: "source_id", on_delete: :nullify
end
