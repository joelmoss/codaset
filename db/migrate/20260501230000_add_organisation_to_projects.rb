# frozen_string_literal: true

class AddOrganisationToProjects < ActiveRecord::Migration[8.1]
  def change
    add_reference :projects, :organisation, type: :uuid, null: false, foreign_key: true
  end
end
