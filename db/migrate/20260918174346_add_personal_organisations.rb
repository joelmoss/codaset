# frozen_string_literal: true

# A card with no organisation used to mean "personal". That made NULL a second kind of tenant,
# with its own visibility rules, its own sync streams and no projects. Every user now owns a real
# organisation instead, so "personal" is an ordinary row and a card always has exactly one tenant.
class AddPersonalOrganisations < ActiveRecord::Migration[8.1]
  def change
    add_column :organisations, :personal, :boolean, null: false, default: false
    add_index :organisations, :creator_id, unique: true, where: 'personal',
                                           name: 'index_organisations_on_one_personal_per_creator'
    change_column_null :cards, :organisation_id, false
  end
end
