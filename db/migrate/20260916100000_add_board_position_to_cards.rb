# frozen_string_literal: true

class AddBoardPositionToCards < ActiveRecord::Migration[8.1]
  def change
    add_column :cards, :board_position, :integer, null: false, default: 0
  end
end
