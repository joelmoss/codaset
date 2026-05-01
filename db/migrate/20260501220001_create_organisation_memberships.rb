# frozen_string_literal: true

class CreateOrganisationMemberships < ActiveRecord::Migration[8.1]
  def change
    create_table :organisation_memberships, id: :uuid do |t|
      t.references :user, type: :uuid, null: false, foreign_key: true
      t.references :organisation, type: :uuid, null: false, foreign_key: true

      t.timestamps
    end

    add_index :organisation_memberships, %i[user_id organisation_id], unique: true
  end
end
