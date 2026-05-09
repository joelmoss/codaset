# frozen_string_literal: true

class AddCreatedByToCards < ActiveRecord::Migration[8.1]
  def up
    add_reference :cards, :created_by, type: :uuid,
                                       foreign_key: { to_table: :users }

    # Backfill existing cards: prefer the card's organisation creator, otherwise the first user.
    # Dev-only data; production has no cards yet.
    execute <<~SQL.squish
      UPDATE cards
         SET created_by_id = COALESCE(
           (SELECT creator_id FROM organisations WHERE organisations.id = cards.organisation_id),
           (SELECT id FROM users ORDER BY created_at ASC LIMIT 1)
         )
       WHERE created_by_id IS NULL
    SQL

    change_column_null :cards, :created_by_id, false
  end

  def down
    remove_reference :cards, :created_by, foreign_key: { to_table: :users }
  end
end
