# frozen_string_literal: true

class AddCreatorToOrganisations < ActiveRecord::Migration[8.1]
  def change
    add_reference :organisations, :creator, type: :uuid, null: false,
                                            foreign_key: { to_table: :users }
  end
end
