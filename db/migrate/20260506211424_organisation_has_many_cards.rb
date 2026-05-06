# frozen_string_literal: true

class OrganisationHasManyCards < ActiveRecord::Migration[8.1]
  def change
    add_reference :cards, :organisation, foreign_key: true
  end
end
