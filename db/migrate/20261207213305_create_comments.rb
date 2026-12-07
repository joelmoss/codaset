# frozen_string_literal: true

# What people say about a card. Not part of its history (CardEvent): a comment changes nothing
# about the card, so writing one neither moves `history_seq` nor locks the card's row. Its author
# may edit it, which stamps `edited_at`, or delete it. Deleting the card takes its comments.
class CreateComments < ActiveRecord::Migration[8.1]
  def change
    create_table :comments do |t|
      t.references :card, type: :uuid, null: false, index: false,
                          foreign_key: { on_delete: :cascade }
      t.references :author, type: :uuid, null: false, foreign_key: { to_table: :users }
      t.text :body, null: false
      t.datetime :edited_at
      t.timestamps
    end
    add_index :comments, %i[card_id created_at]
  end
end
