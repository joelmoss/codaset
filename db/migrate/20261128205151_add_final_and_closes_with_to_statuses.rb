# frozen_string_literal: true

class AddFinalAndClosesWithToStatuses < ActiveRecord::Migration[8.1]
  def change
    add_column :statuses, :final, :boolean, null: false, default: false
    add_reference :statuses, :closes_with_outcome, type: :uuid,
                                                   foreign_key: { to_table: :outcomes }
  end
end
