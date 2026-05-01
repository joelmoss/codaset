# frozen_string_literal: true

class CreateOrganisations < ActiveRecord::Migration[8.1]
  def change
    create_table :organisations, id: :uuid do |t|
      t.string :name

      t.timestamps
    end
  end
end
