# frozen_string_literal: true

class AddHistorySeqToCards < ActiveRecord::Migration[8.1]
  def change
    add_column :cards, :history_seq, :bigint, null: false, default: 0
  end
end
