# frozen_string_literal: true

class ReplaceClosedReasonWithOutcome < ActiveRecord::Migration[8.1]
  def change
    remove_column :cards, :closed_reason, :integer
    add_reference :cards, :outcome, type: :uuid, null: true, foreign_key: true
  end
end
