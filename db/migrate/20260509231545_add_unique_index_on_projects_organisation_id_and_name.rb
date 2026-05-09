# frozen_string_literal: true

class AddUniqueIndexOnProjectsOrganisationIdAndName < ActiveRecord::Migration[8.1]
  def change
    remove_index :projects, :organisation_id
    add_index :projects, %i[organisation_id name], unique: true
  end
end
