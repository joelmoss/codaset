# frozen_string_literal: true

class AddClientToDevices < ActiveRecord::Migration[8.1]
  def change
    add_column :devices, :client, :string
  end
end
