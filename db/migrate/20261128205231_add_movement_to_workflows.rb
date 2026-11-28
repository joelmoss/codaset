# frozen_string_literal: true

class AddMovementToWorkflows < ActiveRecord::Migration[8.1]
  def change
    add_column :workflows, :movement, :integer, null: false, default: 0
  end
end
