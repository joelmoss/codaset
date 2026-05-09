# frozen_string_literal: true

class RenameCardsCreatedByIdToCreatorId < ActiveRecord::Migration[8.1]
  def change
    rename_column :cards, :created_by_id, :creator_id
  end
end
