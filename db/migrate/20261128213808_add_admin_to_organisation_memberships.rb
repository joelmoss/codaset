# frozen_string_literal: true

class AddAdminToOrganisationMemberships < ActiveRecord::Migration[8.1]
  def change
    add_column :organisation_memberships, :admin, :boolean, default: false, null: false
  end
end
