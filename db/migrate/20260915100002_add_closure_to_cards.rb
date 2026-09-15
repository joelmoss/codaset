# frozen_string_literal: true

class AddClosureToCards < ActiveRecord::Migration[8.1]
  def change
    # Closure is orthogonal to position: a closed card keeps its (pipeline, lane) and reopening
    # restores it exactly. That is why these are columns rather than another lane.
    change_table :cards, bulk: true do |t|
      t.datetime :closed_at
      t.integer :closed_reason
    end

    add_reference :cards, :closed_by, type: :uuid, null: true, foreign_key: { to_table: :users }
  end
end
