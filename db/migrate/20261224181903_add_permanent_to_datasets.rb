# frozen_string_literal: true

# Set on the dataset that production's one replacement makes (Dogfood::Reset), which refuses to
# replace it whatever the settings say.
class AddPermanentToDatasets < ActiveRecord::Migration[8.1]
  def change
    add_column :datasets, :permanent, :boolean, null: false, default: false
  end
end
