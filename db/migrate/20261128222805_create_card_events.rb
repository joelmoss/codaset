# frozen_string_literal: true

# A card's history beyond its moves: closing, reopening and their undos (ADR 0004). Moves stay in
# `transitions`, which say where a card is; these say what else happened to it. Append-only.
class CreateCardEvents < ActiveRecord::Migration[8.1]
  def change
    create_table :card_events do |t|
      t.references :card, type: :uuid, null: false, foreign_key: { on_delete: :cascade }
      t.references :actor, type: :uuid, foreign_key: { to_table: :users, on_delete: :nullify }
      t.string :action, null: false
      t.jsonb :details, null: false, default: {}
      t.datetime :created_at, null: false
    end
  end
end
