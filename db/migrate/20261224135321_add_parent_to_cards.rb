# frozen_string_literal: true

# A child names its parent and its place in the parent's own order of children. Deleting a parent
# leaves its children standing on their own.
class AddParentToCards < ActiveRecord::Migration[8.1]
  def change
    change_table :cards, bulk: true do |t|
      t.references :parent, type: :uuid, index: false,
                            foreign_key: { to_table: :cards, on_delete: :nullify }
      t.integer :child_position
      t.index %i[parent_id child_position]
      t.check_constraint 'parent_id <> id', name: 'cards_parent_is_another_card'
    end
  end
end
