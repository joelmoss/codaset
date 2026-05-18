# frozen_string_literal: true

class AddCardType < ActiveRecord::Migration[8.1]
  def change
    add_column :cards, :type, :integer
    add_index :cards, :type
  end
end
