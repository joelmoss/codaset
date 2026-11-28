# frozen_string_literal: true

class AddRulesToStatuses < ActiveRecord::Migration[8.1]
  def change
    change_table :statuses, bulk: true do |t|
      t.boolean :requires_assignee, null: false, default: false
      t.integer :card_limit
      t.boolean :card_limit_blocks, null: false, default: false
    end
  end
end
